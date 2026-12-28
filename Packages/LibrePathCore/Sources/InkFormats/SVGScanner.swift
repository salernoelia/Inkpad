import Foundation

/// A forgiving byte scanner for the small languages inside SVG attributes.
struct SVGScanner {
    let bytes: [UInt8]
    var index = 0

    init(_ string: String) { bytes = Array(string.utf8) }

    var isAtEnd: Bool { index >= bytes.count }
    var peek: UInt8? { index < bytes.count ? bytes[index] : nil }

    static func isSpace(_ b: UInt8) -> Bool { b == 0x20 || b == 0x09 || b == 0x0A || b == 0x0D || b == 0x0C }
    static func isDigit(_ b: UInt8) -> Bool { b >= 0x30 && b <= 0x39 }

    mutating func skipSpaces() {
        while let b = peek, Self.isSpace(b) { index += 1 }
    }

    /// Whitespace and commas, which separate list items.
    mutating func skipSeparators() {
        while let b = peek, Self.isSpace(b) || b == UInt8(ascii: ",") { index += 1 }
    }

    mutating func consume(_ byte: UInt8) -> Bool {
        guard peek == byte else { return false }
        index += 1
        return true
    }

    /// The next number after any separators. Returns nil, without consuming
    /// anything else, if none starts here or if it does not fit in a `Double`.
    mutating func number() -> Double? {
        skipSeparators()
        var i = index
        func digits() -> Int {
            let start = i
            while i < bytes.count, Self.isDigit(bytes[i]) { i += 1 }
            return i - start
        }
        if i < bytes.count, bytes[i] == UInt8(ascii: "+") || bytes[i] == UInt8(ascii: "-") { i += 1 }
        var count = digits()
        if i < bytes.count, bytes[i] == UInt8(ascii: ".") {
            i += 1
            count += digits()
        }
        guard count > 0 else { return nil }
        // An exponent only counts if digits follow, so that "2em" stays a unit.
        if i < bytes.count, bytes[i] == UInt8(ascii: "e") || bytes[i] == UInt8(ascii: "E") {
            var j = i + 1
            if j < bytes.count, bytes[j] == UInt8(ascii: "+") || bytes[j] == UInt8(ascii: "-") { j += 1 }
            if j < bytes.count, Self.isDigit(bytes[j]) {
                i = j
                _ = digits()
            }
        }
        guard let value = Double(String(decoding: bytes[index..<i], as: UTF8.self)), value.isFinite else { return nil }
        index = i
        return value
    }

    /// A single `0` or `1`, which arc commands may write without separators.
    mutating func flag() -> Bool? {
        skipSeparators()
        if consume(UInt8(ascii: "0")) { return false }
        if consume(UInt8(ascii: "1")) { return true }
        return nil
    }

    /// Everything not yet consumed.
    var remainder: String { String(decoding: bytes[min(index, bytes.count)...], as: UTF8.self) }

    static func numbers(in string: String) -> [Double] {
        var scanner = SVGScanner(string)
        var result: [Double] = []
        while let value = scanner.number() { result.append(value) }
        return result
    }
}
