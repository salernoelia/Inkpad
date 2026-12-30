import Foundation
import zlib

public enum ZipError: Error, Equatable {
    case notAZipArchive
    case unsupported(String)
    case corrupt(String)
}

/// The small subset of ZIP and gzip that the document formats need, on top of
/// the system's DEFLATE. No ZIP64 and no encryption.
public enum Zip {
    static func crc32(_ data: Data) -> UInt32 {
        data.withUnsafeBytes { crc32($0) }
    }

    /// zlib's, which uses the processor's CRC instructions.
    private static func crc32(_ bytes: UnsafeRawBufferPointer) -> UInt32 {
        var crc = zlib.crc32(0, nil, 0)
        var at = 0
        while at < bytes.count {
            let length = min(bytes.count - at, 1 << 30)
            crc = zlib.crc32(crc, bytes.baseAddress!.assumingMemoryBound(to: Bytef.self) + at, uInt(length))
            at += length
        }
        return UInt32(crc)
    }

    /// The input is cut here to be compressed on all cores. Fixed, so that the
    /// output does not depend on the machine.
    static let deflateBlockSize = 1 << 20

    /// Raw DEFLATE (RFC 1951).
    static func deflate(_ data: Data) throws -> Data {
        let count = max(1, (data.count + deflateBlockSize - 1) / deflateBlockSize)
        var blocks = [Data?](repeating: nil, count: count)
        data.withUnsafeBytes { bytes in
            blocks.withUnsafeMutableBufferPointer { results in
                nonisolated(unsafe) let results = results
                nonisolated(unsafe) let bytes = bytes
                DispatchQueue.concurrentPerform(iterations: count) { index in
                    let start = index * deflateBlockSize
                    let block = UnsafeRawBufferPointer(rebasing: bytes[start..<min(start + deflateBlockSize, bytes.count)])
                    results[index] = deflateBlock(block, isLast: index == count - 1)
                }
            }
        }
        var output = Data()
        output.reserveCapacity(blocks.reduce(0) { $0 + ($1?.count ?? 0) })
        for block in blocks {
            guard let block else { throw ZipError.corrupt("could not deflate") }
            output.append(block)
        }
        return output
    }

    /// One block as its own stream. A full flush ends it on a byte boundary
    /// without marking the end, so the next block's stream simply follows.
    private static func deflateBlock(_ input: UnsafeRawBufferPointer, isLast: Bool) -> Data? {
        var stream = z_stream()
        // Level 5 is what Foundation's `.zlib` compression uses. Negative window bits mean no header.
        guard deflateInit2_(&stream, 5, Z_DEFLATED, -15, 8, Z_DEFAULT_STRATEGY, ZLIB_VERSION,
                            Int32(MemoryLayout<z_stream>.size)) == Z_OK else { return nil }
        defer { deflateEnd(&stream) }
        stream.next_in = input.baseAddress.map { UnsafeMutablePointer(mutating: $0.assumingMemoryBound(to: Bytef.self)) }
        stream.avail_in = uInt(input.count)
        var output = Data()
        var chunk = [UInt8](repeating: 0, count: max(1024, Int(deflateBound(&stream, uLong(input.count))) + 16))
        repeat {
            let status = chunk.withUnsafeMutableBufferPointer { buffer in
                stream.next_out = buffer.baseAddress
                stream.avail_out = uInt(buffer.count)
                return zlib.deflate(&stream, isLast ? Z_FINISH : Z_FULL_FLUSH)
            }
            guard status == Z_OK || status == Z_STREAM_END else { return nil }
            output.append(contentsOf: chunk[0..<(chunk.count - Int(stream.avail_out))])
            // Room left over means that everything has been written.
        } while stream.avail_out == 0
        return output
    }

    /// `expecting` is the size the container names, if it names one. It is not
    /// trusted: it only saves growing the buffer, and nothing beyond it is kept.
    static func inflate(_ data: Data, expecting: Int? = nil) throws -> Data {
        try data.withUnsafeBytes { try inflate($0, expecting: expecting) }
    }

    /// Reads `bytes` in place; the result is a copy of its own.
    private static func inflate(_ bytes: UnsafeRawBufferPointer, expecting: Int?) throws -> Data {
        if let output = inflateStream(bytes, limit: expecting) { return output }
        // zlib is strict about how a stream ends. Whatever it gives up on is left
        // to Foundation, so that the same files open as before.
        let source = bytes.baseAddress.map {
            NSData(bytesNoCopy: UnsafeMutableRawPointer(mutating: $0), length: bytes.count, freeWhenDone: false)
        } ?? NSData()
        do {
            return try source.decompressed(using: .zlib) as Data
        } catch {
            throw ZipError.corrupt("could not inflate")
        }
    }

    /// Several times faster than Foundation. Nil if the stream does not end
    /// properly, or would be longer than `limit`.
    private static func inflateStream(_ input: UnsafeRawBufferPointer, limit: Int?) -> Data? {
        guard let base = input.baseAddress, input.count < Int(uInt.max) else { return nil }
        let limit = min(limit ?? Int(Int32.max), Int(Int32.max))
        var stream = z_stream()
        guard inflateInit2_(&stream, -15, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else { return nil }
        defer { inflateEnd(&stream) }
        stream.next_in = UnsafeMutablePointer(mutating: base.assumingMemoryBound(to: Bytef.self))
        stream.avail_in = uInt(input.count)

        // One byte more than the limit shows that the stream goes past it.
        var capacity = min(limit + 1, max(1 << 16, input.count * 8))
        guard var buffer = malloc(capacity) else { return nil }
        var written = 0
        while true {
            stream.next_out = buffer.assumingMemoryBound(to: Bytef.self) + written
            stream.avail_out = uInt(capacity - written)
            let status = zlib.inflate(&stream, Z_NO_FLUSH)
            written = capacity - Int(stream.avail_out)
            if status == Z_STREAM_END, written <= limit {
                return Data(bytesNoCopy: buffer, count: written, deallocator: .free)
            }
            // Anything but a full buffer means that the stream is no good.
            guard status == Z_OK, stream.avail_out == 0, capacity <= limit,
                  let grown = realloc(buffer, min(limit + 1, capacity * 2)) else { break }
            buffer = grown
            capacity = min(limit + 1, capacity * 2)
        }
        free(buffer)
        return nil
    }

    // MARK: ZIP

    public static func pack(_ entries: [String: Data]) throws -> Data {
        var output = Data()
        var directory = Data()
        for name in entries.keys.sorted() {
            let data = entries[name]!
            let nameData = Data(name.utf8)
            guard data.count < Int(UInt32.max), nameData.count < Int(UInt16.max) else {
                throw ZipError.unsupported("entry too large")
            }
            // Already compressed formats are stored as they are.
            let compressed = data.isEmpty || name.hasSuffix(".png") || name.hasPrefix("images/") ? nil : try deflate(data)
            let method: UInt16 = compressed.map { $0.count < data.count } == true ? 8 : 0
            let payload = method == 8 ? compressed! : data
            let crc = crc32(data)
            let offset = output.count

            var fixed = Data()
            fixed.append(little: UInt16(20))       // version needed
            fixed.append(little: UInt16(0x0800))   // names are UTF-8
            fixed.append(little: method)
            fixed.append(little: UInt32(0x0021_0000))  // 1980-01-01, for reproducible output
            fixed.append(little: crc)
            fixed.append(little: UInt32(payload.count))
            fixed.append(little: UInt32(data.count))
            fixed.append(little: UInt16(nameData.count))
            fixed.append(little: UInt16(0))        // extra length

            output.append(little: UInt32(0x0403_4b50))
            output.append(fixed)
            output.append(nameData)
            output.append(payload)

            directory.append(little: UInt32(0x0201_4b50))
            directory.append(little: UInt16(20))   // version made by
            directory.append(fixed)
            directory.append(little: UInt16(0))    // comment
            directory.append(little: UInt16(0))    // disk
            directory.append(little: UInt16(0))    // internal attributes
            directory.append(little: UInt32(0))    // external attributes
            directory.append(little: UInt32(offset))
            directory.append(nameData)
        }
        guard output.count + directory.count < Int(UInt32.max), entries.count < Int(UInt16.max) else {
            throw ZipError.unsupported("archive too large")
        }
        let directoryOffset = output.count
        output.append(directory)
        output.append(little: UInt32(0x0605_4b50))
        output.append(little: UInt16(0))
        output.append(little: UInt16(0))
        output.append(little: UInt16(entries.count))
        output.append(little: UInt16(entries.count))
        output.append(little: UInt32(directory.count))
        output.append(little: UInt32(directoryOffset))
        output.append(little: UInt16(0))
        return output
    }

    public static func isZip(_ data: Data) -> Bool {
        data.starts(with: [0x50, 0x4b, 0x03, 0x04])
    }

    public static func unpack(_ data: Data) throws -> [String: Data] {
        try data.withUnsafeBytes { try unpack($0) }
    }

    private static func unpack(_ bytes: UnsafeRawBufferPointer) throws -> [String: Data] {
        guard bytes.count >= 22 else { throw ZipError.notAZipArchive }

        func u16(_ at: Int) throws -> Int {
            guard at >= 0, at + 2 <= bytes.count else { throw ZipError.corrupt("truncated") }
            return Int(bytes[at]) | Int(bytes[at + 1]) << 8
        }
        func u32(_ at: Int) throws -> Int {
            try u16(at) | u16(at + 2) << 16
        }

        // The end record sits before an optional comment of up to 64 KiB.
        var end = bytes.count - 22
        while end >= 0, end >= bytes.count - 22 - 65536 {
            if bytes[end] == 0x50, bytes[end + 1] == 0x4b, bytes[end + 2] == 5, bytes[end + 3] == 6 { break }
            end -= 1
        }
        guard end >= 0, try u32(end) == 0x0605_4b50 else { throw ZipError.notAZipArchive }

        let count = try u16(end + 10)
        var at = try u32(end + 16)
        var result: [String: Data] = [:]
        var total = 0
        for _ in 0..<count {
            guard try u32(at) == 0x0201_4b50 else { throw ZipError.corrupt("bad directory") }
            let flags = try u16(at + 8)
            let method = try u16(at + 10)
            let crc = try u32(at + 16)
            let compressedSize = try u32(at + 20)
            let size = try u32(at + 24)
            let nameLength = try u16(at + 28)
            let extraLength = try u16(at + 30)
            let commentLength = try u16(at + 32)
            let local = try u32(at + 42)
            guard at + 46 + nameLength <= bytes.count else { throw ZipError.corrupt("truncated") }
            let name = String(decoding: bytes[(at + 46)..<(at + 46 + nameLength)], as: UTF8.self)
            at += 46 + nameLength + extraLength + commentLength

            if name.hasSuffix("/") { continue }
            guard flags & 1 == 0 else { throw ZipError.unsupported("encrypted entry") }
            total += size
            guard total < 2_000_000_000 else { throw ZipError.unsupported("archive too large") }

            guard try u32(local) == 0x0403_4b50 else { throw ZipError.corrupt("bad entry header") }
            let start = try local + 30 + u16(local + 26) + u16(local + 28)
            guard start + compressedSize <= bytes.count else { throw ZipError.corrupt("truncated entry") }
            let payload = UnsafeRawBufferPointer(rebasing: bytes[start..<(start + compressedSize)])
            let content: Data
            switch method {
            case 0: content = Data(payload)
            case 8: content = try inflate(payload, expecting: size)
            default: throw ZipError.unsupported("compression method \(method)")
            }
            guard content.count == size, crc32(content) == UInt32(crc) else { throw ZipError.corrupt("checksum mismatch") }
            result[name] = content
        }
        return result
    }

    // MARK: gzip

    public static func isGzip(_ data: Data) -> Bool { data.starts(with: [0x1f, 0x8b]) }

    public static func gzip(_ data: Data) throws -> Data {
        var output = Data([0x1f, 0x8b, 8, 0, 0, 0, 0, 0, 0, 3])
        output.append(data.isEmpty ? Data([3, 0]) : try deflate(data))
        output.append(little: crc32(data))
        output.append(little: UInt32(truncatingIfNeeded: data.count))
        return output
    }

    public static func gunzip(_ data: Data) throws -> Data {
        try data.withUnsafeBytes { try gunzip($0) }
    }

    private static func gunzip(_ bytes: UnsafeRawBufferPointer) throws -> Data {
        guard bytes.count >= 18, bytes[0] == 0x1f, bytes[1] == 0x8b, bytes[2] == 8 else {
            throw ZipError.notAZipArchive
        }
        let flags = bytes[3]
        var at = 10
        if flags & 4 != 0 {
            guard at + 2 <= bytes.count else { throw ZipError.corrupt("truncated") }
            at += 2 + Int(bytes[at]) + Int(bytes[at + 1]) << 8
        }
        for flag in [UInt8(8), 16] where flags & flag != 0 {
            while at < bytes.count, bytes[at] != 0 { at += 1 }
            at += 1
        }
        if flags & 2 != 0 { at += 2 }
        guard at <= bytes.count - 8 else { throw ZipError.corrupt("truncated") }
        let content = try inflate(UnsafeRawBufferPointer(rebasing: bytes[at..<(bytes.count - 8)]), expecting: nil)
        let expected = bytes[(bytes.count - 8)..<(bytes.count - 4)].reversed().reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        guard crc32(content) == expected else { throw ZipError.corrupt("checksum mismatch") }
        return content
    }
}

private extension Data {
    mutating func append<T: FixedWidthInteger>(little value: T) {
        Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
    }
}
