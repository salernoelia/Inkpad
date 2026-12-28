import Foundation

public enum ZipError: Error, Equatable {
    case notAZipArchive
    case unsupported(String)
    case corrupt(String)
}

/// The small subset of ZIP and gzip that the document formats need, on top of
/// the system's DEFLATE. No ZIP64 and no encryption.
public enum Zip {
    private static let crcTable: [UInt32] = (0..<256).map { i in
        var c = UInt32(i)
        for _ in 0..<8 { c = c & 1 != 0 ? 0xEDB8_8320 ^ (c >> 1) : c >> 1 }
        return c
    }

    static func crc32(_ data: Data) -> UInt32 {
        var c: UInt32 = 0xFFFF_FFFF
        data.withUnsafeBytes { buffer in
            for byte in buffer { c = crcTable[Int((c ^ UInt32(byte)) & 0xFF)] ^ (c >> 8) }
        }
        return c ^ 0xFFFF_FFFF
    }

    /// Raw DEFLATE (RFC 1951).
    static func deflate(_ data: Data) throws -> Data {
        try (data as NSData).compressed(using: .zlib) as Data
    }

    static func inflate(_ data: Data) throws -> Data {
        do {
            return try (data as NSData).decompressed(using: .zlib) as Data
        } catch {
            throw ZipError.corrupt("could not inflate")
        }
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
        let bytes = [UInt8](data)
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
            let payload = Data(bytes[start..<(start + compressedSize)])
            let content: Data
            switch method {
            case 0: content = payload
            case 8: content = try inflate(payload)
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
        let bytes = [UInt8](data)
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
        let content = try inflate(Data(bytes[at..<(bytes.count - 8)]))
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
