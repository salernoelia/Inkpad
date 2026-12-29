import Foundation
import InkGeometry

/// Pixel size and type of an encoded image, read from its header.
public struct ImageHeader: Hashable, Sendable {
    public var pixelSize: Size2
    public var mimeType: String

    /// Reads PNG, JPEG and GIF headers. Returns nil for anything else and for
    /// truncated or zero-sized images.
    public init?(data: Data) {
        // Data slices keep their parent's indices, so work on a zero-based view.
        let count = data.count
        func byte(_ i: Int) -> Int { Int(data[data.startIndex + i]) }
        func big16(_ i: Int) -> Int { byte(i) << 8 | byte(i + 1) }
        func big32(_ i: Int) -> Int { big16(i) << 16 | big16(i + 2) }
        func matches(_ signature: [UInt8], at offset: Int = 0) -> Bool {
            guard count >= offset + signature.count else { return false }
            return signature.enumerated().allSatisfy { byte(offset + $0.offset) == Int($0.element) }
        }

        var width = 0
        var height = 0
        if matches([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) {
            guard count >= 24, matches(Array("IHDR".utf8), at: 12) else { return nil }
            width = big32(16)
            height = big32(20)
            mimeType = "image/png"
        } else if matches(Array("GIF87a".utf8)) || matches(Array("GIF89a".utf8)) {
            guard count >= 10 else { return nil }
            width = byte(6) | byte(7) << 8
            height = byte(8) | byte(9) << 8
            mimeType = "image/gif"
        } else if matches([0xFF, 0xD8]) {
            var i = 2
            while i + 1 < count {
                guard byte(i) == 0xFF else { i += 1; continue }
                let marker = byte(i + 1)
                // Fill bytes and markers without a payload.
                if marker == 0xFF { i += 1; continue }
                if marker == 0x00 || marker == 0x01 || (0xD0...0xD8).contains(marker) { i += 2; continue }
                if marker == 0xD9 || marker == 0xDA { return nil }
                guard i + 3 < count else { return nil }
                let length = big16(i + 2)
                guard length >= 2 else { return nil }
                if (0xC0...0xCF).contains(marker), marker != 0xC4, marker != 0xC8, marker != 0xCC {
                    guard i + 8 < count else { return nil }
                    height = big16(i + 5)
                    width = big16(i + 7)
                    break
                }
                i += 2 + length
            }
            mimeType = "image/jpeg"
        } else {
            return nil
        }
        guard width > 0, height > 0 else { return nil }
        pixelSize = Size2(Double(width), Double(height))
    }
}
