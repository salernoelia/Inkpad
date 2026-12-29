import Foundation
import InkGeometry
import InkModel

/// Lengths and colours as the legacy importer reads them. Its user unit is the
/// point, and CSS pixels are taken to be 1/90 inch, that is 0.8 pt.
public enum SVGValues {
    /// A length in points. `bound` is what 100% means.
    public static func length(_ string: String, relativeTo bound: Double) -> Double? {
        var scanner = SVGScanner(string)
        scanner.skipSpaces()
        guard let value = scanner.number() else { return nil }
        let unit = scanner.remainder.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let factor: Double
        switch unit {
        case "%": factor = bound / 100
        case "px": factor = 0.8
        case "pc": factor = 15 * 0.8
        case "mm": factor = 3.543307 * 0.8
        case "cm": factor = 35.43307 * 0.8
        case "in": factor = 90 * 0.8
        case "em": factor = 12
        case "ex": factor = 8
        default: factor = 1
        }
        let result = value * factor
        return result.isFinite && abs(result) <= SVGPathParser.coordinateLimit ? result : nil
    }

    /// A colour keyword, `#rgb[a]`, `#rrggbb[aa]`, `rgb()`, `rgba()`, `hsl()` or
    /// `hsla()`. Returns nil for anything else.
    public static func color(_ string: String) -> InkColor? {
        let source = string.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if source.hasPrefix("#") { return hexColor(source.utf8.dropFirst()) }
        if source == "transparent" { return .clear }
        if let value = SVGColorNames.table[source] {
            return InkColor(red: Double(value >> 16 & 0xFF) / 255, green: Double(value >> 8 & 0xFF) / 255,
                            blue: Double(value & 0xFF) / 255)
        }
        guard let open = source.firstIndex(of: "("), source.hasSuffix(")") else { return nil }
        let name = source[..<open]
        let arguments = source[source.index(after: open)..<source.index(before: source.endIndex)]
            .split(whereSeparator: { $0 == "," || $0 == "/" || $0.isWhitespace })
        guard arguments.count == 3 || arguments.count == 4 else { return nil }
        var values: [Double] = []
        var percents: [Bool] = []
        for argument in arguments {
            var scanner = SVGScanner(String(argument))
            guard let v = scanner.number() else { return nil }
            values.append(v)
            percents.append(scanner.consume(UInt8(ascii: "%")))
        }
        let alpha = values.count == 4 ? (percents[3] ? values[3] / 100 : values[3]) : 1
        switch name {
        case "rgb", "rgba":
            func channel(_ i: Int) -> Double { values[i] / (percents[i] ? 100 : 255) }
            return InkColor(red: channel(0), green: channel(1), blue: channel(2), alpha: alpha)
        case "hsl", "hsla":
            var h = values[0] / 360
            h -= h.rounded(.down)
            let s = min(1, max(0, values[1] / 100))
            let l = min(1, max(0, values[2] / 100))
            let v = l + s * min(l, 1 - l)
            return InkColor(hue: h, saturation: v > 0 ? 2 * (1 - l / v) : 0, brightness: v, alpha: alpha)
        default:
            return nil
        }
    }

    private static func hexColor(_ digits: Substring.UTF8View.SubSequence) -> InkColor? {
        var values: [Int] = []
        for b in digits {
            guard let v = Character(UnicodeScalar(b)).hexDigitValue else { return nil }
            values.append(v)
            if values.count > 8 { return nil }
        }
        let channels: [Int]
        switch values.count {
        case 3, 4: channels = values.map { $0 * 17 }
        case 6, 8: channels = stride(from: 0, to: values.count, by: 2).map { values[$0] * 16 + values[$0 + 1] }
        default: return nil
        }
        return InkColor(red: Double(channels[0]) / 255, green: Double(channels[1]) / 255, blue: Double(channels[2]) / 255,
                        alpha: channels.count > 3 ? Double(channels[3]) / 255 : 1)
    }

    /// Splits `style="a: b; c: d"`, ignoring comments.
    static func declarations(_ style: String) -> [String: String] {
        var result: [String: String] = [:]
        // Semicolons inside quotes or parentheses (data: URIs) do not separate.
        var quote: Character?
        var depth = 0
        var current = ""
        func commit() {
            if let colon = current.firstIndex(of: ":") {
                let key = current[..<colon].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                var value = current[current.index(after: colon)...].trimmingCharacters(in: .whitespacesAndNewlines)
                if let important = value.range(of: "!important") {
                    value = value[..<important.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
                }
                if !key.isEmpty, !value.isEmpty { result[key] = value }
            }
            current = ""
        }
        var inComment = false
        var previous: Character = " "
        for character in style {
            defer { previous = character }
            if inComment {
                if previous == "*", character == "/" {
                    inComment = false
                    current.append(" ")
                }
                continue
            }
            if quote == nil, previous == "/", character == "*" {
                inComment = true
                current.removeLast()
                continue
            }
            if let q = quote {
                if character == q { quote = nil }
            } else if character == "\"" || character == "'" {
                quote = character
            } else if character == "(" {
                depth += 1
            } else if character == ")" {
                depth -= 1
            } else if character == ";", depth <= 0 {
                commit()
                continue
            }
            current.append(character)
        }
        commit()
        return result
    }
}
