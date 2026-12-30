import Foundation
@testable import InkCoreGraphics
import Testing

/// Bytes that compress somewhat, the same on every run.
private func sample(_ count: Int) -> Data {
    var state: UInt64 = 1
    var bytes = [UInt8](repeating: 0, count: count)
    for i in bytes.indices {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        bytes[i] = UInt8(ascii: "a") + UInt8(state >> 60)
    }
    return Data(bytes)
}

private let sizes = [0, 1, 1000, Zip.deflateBlockSize - 1, Zip.deflateBlockSize, Zip.deflateBlockSize + 1,
                     3 * Zip.deflateBlockSize + 12345]

@Suite struct ZipBlockTests {
    @Test func checksumsAreStandard() {
        #expect(Zip.crc32(Data("123456789".utf8)) == 0xCBF4_3926)
        #expect(Zip.crc32(Data()) == 0)
        #expect(Zip.crc32(Data("x123456789".utf8).dropFirst()) == 0xCBF4_3926)
    }

    @Test(arguments: sizes)
    func blocksMakeOneStream(size: Int) throws {
        let data = sample(size)
        let compressed = try Zip.deflate(data)
        #expect(try Zip.deflate(data) == compressed)
        #expect(try Zip.inflate(compressed, expecting: size) == data)
        #expect(try Zip.inflate(compressed) == data)
        // Foundation reads it as one stream too.
        if size > 0 { #expect(try (compressed as NSData).decompressed(using: .zlib) as Data == data) }
    }

    @Test func archivesOpenHereAndWithUnzip() throws {
        let entries = ["big.json": sample(2_500_000), "empty": Data(), "images/a": sample(100), "small.json": sample(5000)]
        let archive = try Zip.pack(entries)
        #expect(try Zip.pack(entries) == archive)
        #expect(try Zip.unpack(archive) == entries)
        // A slice does not start at index zero.
        #expect(try Zip.unpack((Data([1, 2, 3]) + archive).dropFirst(3)) == entries)
        #if os(macOS)
        let file = URL.temporaryDirectory.appending(path: "zip-\(UUID().uuidString).zip")
        try archive.write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let unzip = Process()
        unzip.executableURL = URL(filePath: "/usr/bin/unzip")
        unzip.arguments = ["-tq", file.path]
        unzip.standardOutput = FileHandle.nullDevice
        try unzip.run()
        unzip.waitUntilExit()
        #expect(unzip.terminationStatus == 0)
        #endif
    }

    @Test func damagedStreamsAreRefused() throws {
        let data = sample(3000)
        let zipped = try Zip.gzip(data)
        #expect(try Zip.gunzip(zipped) == data)
        #expect(throws: ZipError.self) { try Zip.gunzip(zipped.prefix(zipped.count / 2)) }
        #expect(throws: ZipError.self) { try Zip.gunzip(Data(zipped.prefix(10) + [0xFF, 0xFF] + zipped.suffix(8))) }

        var archive = try Zip.pack(["a.json": data])
        archive[60] ^= 0xFF
        #expect(throws: ZipError.self) { try Zip.unpack(archive) }
    }

    /// The size in the directory is only a claim.
    @Test func wrongSizesAreRefused() throws {
        let data = sample(100_000)
        let compressed = try Zip.deflate(data)
        for claimed in [0, 10, 99_999] {
            #expect(try Zip.inflate(compressed, expecting: claimed) == data, "Foundation is the fallback")
        }
        var archive = try Zip.pack(["a.json": data])
        let directory = try #require(archive.range(of: Data([0x50, 0x4B, 1, 2]))).lowerBound
        for claimed: UInt32 in [0, 10, 99_999, 100_001, 1_000_000_000] {
            withUnsafeBytes(of: claimed.littleEndian) { archive.replaceSubrange(directory + 24..<directory + 28, with: $0) }
            #expect(throws: ZipError.corrupt("checksum mismatch")) { try Zip.unpack(archive) }
        }
    }
}
