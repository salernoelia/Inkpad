import Foundation

/// A colour stored as hue, saturation, brightness and alpha, all in 0...1.
public struct InkColor: Hashable, Sendable, Codable {
    public var hue: Double
    public var saturation: Double
    public var brightness: Double
    public var alpha: Double

    public init(hue: Double, saturation: Double, brightness: Double, alpha: Double = 1) {
        self.hue = Self.clamp(hue)
        self.saturation = Self.clamp(saturation)
        self.brightness = Self.clamp(brightness)
        self.alpha = Self.clamp(alpha)
    }

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        let r = Self.clamp(red), g = Self.clamp(green), b = Self.clamp(blue)
        let maxValue = max(r, g, b)
        let delta = maxValue - min(r, g, b)
        var h = 0.0
        if delta > 0 {
            if maxValue == r {
                h = (g - b) / delta
            } else if maxValue == g {
                h = 2 + (b - r) / delta
            } else {
                h = 4 + (r - g) / delta
            }
            h /= 6
            if h < 0 { h += 1 }
        }
        self.init(hue: h, saturation: maxValue > 0 ? delta / maxValue : 0, brightness: maxValue, alpha: alpha)
    }

    public init(white: Double, alpha: Double = 1) {
        self.init(hue: 0, saturation: 0, brightness: white, alpha: alpha)
    }

    public static let black = InkColor(white: 0)
    public static let white = InkColor(white: 1)
    public static let gray = InkColor(white: 0.5)
    public static let clear = InkColor(white: 0, alpha: 0)
    public static let red = InkColor(red: 1, green: 0, blue: 0)
    public static let green = InkColor(red: 0, green: 1, blue: 0)
    public static let blue = InkColor(red: 0, green: 0, blue: 1)

    private static func clamp(_ v: Double) -> Double { v.isFinite ? min(1, max(0, v)) : 0 }

    public var rgb: (red: Double, green: Double, blue: Double) {
        if saturation == 0 { return (brightness, brightness, brightness) }
        let h = (hue >= 1 ? 0 : hue) * 6
        let sector = Int(h)
        let f = h - Double(sector)
        let p = brightness * (1 - saturation)
        let q = brightness * (1 - saturation * f)
        let t = brightness * (1 - saturation * (1 - f))
        switch sector {
        case 0: return (brightness, t, p)
        case 1: return (q, brightness, p)
        case 2: return (p, brightness, t)
        case 3: return (p, q, brightness)
        case 4: return (t, p, brightness)
        default: return (brightness, p, q)
        }
    }

    /// `#rrggbb`, ignoring alpha.
    public var hexString: String {
        let c = rgb
        func byte(_ v: Double) -> Int { Int((v * 255).rounded()) }
        return String(format: "#%02x%02x%02x", byte(c.red), byte(c.green), byte(c.blue))
    }

    /// Reads `#rrggbb`, `rrggbb` or the three digit short form.
    public init?(hex: String, alpha: Double = 1) {
        var digits = hex.trimmingCharacters(in: .whitespaces)
        if digits.hasPrefix("#") { digits.removeFirst() }
        if digits.count == 3 { digits = digits.map { "\($0)\($0)" }.joined() }
        guard digits.count == 6, digits.allSatisfy(\.isHexDigit), let value = UInt32(digits, radix: 16) else { return nil }
        self.init(red: Double(value >> 16 & 0xff) / 255, green: Double(value >> 8 & 0xff) / 255,
                  blue: Double(value & 0xff) / 255, alpha: alpha)
    }

    /// Where saturation and brightness lie on a disc of one hue, in the unit
    /// circle with y down: white upper left, the pure hue upper right and black
    /// below. A square squeezed into a circle, so that no shade is left out.
    public var shadePoint: (x: Double, y: Double) {
        let x = saturation * 2 - 1, y = 1 - brightness * 2
        return (x * (1 - y * y / 2).squareRoot(), y * (1 - x * x / 2).squareRoot())
    }

    /// The colour at a point of that disc. Points outside are pulled onto its rim.
    public init(hue: Double, shadeX: Double, shadeY: Double, alpha: Double = 1) {
        let length = max(1, (shadeX * shadeX + shadeY * shadeY).squareRoot())
        let u = shadeX / length, v = shadeY / length
        let difference = u * u - v * v, root = 2 * 2.0.squareRoot()
        func side(_ base: Double, _ t: Double) -> Double {
            (max(0, base + root * t).squareRoot() - max(0, base - root * t).squareRoot()) / 2
        }
        let x = side(2 + difference, u), y = side(2 - difference, v)
        self.init(hue: hue, saturation: (x + 1) / 2, brightness: (1 - y) / 2, alpha: alpha)
    }

    public func withAlpha(_ alpha: Double) -> InkColor {
        InkColor(hue: hue, saturation: saturation, brightness: brightness, alpha: alpha)
    }

    public var inverted: InkColor {
        let c = rgb
        return InkColor(red: 1 - c.red, green: 1 - c.green, blue: 1 - c.blue, alpha: alpha)
    }

    public func colorBalance(red: Double, green: Double, blue: Double) -> InkColor {
        let c = rgb
        return InkColor(red: c.red + red, green: c.green + green, blue: c.blue + blue, alpha: alpha)
    }

    /// Hue shifts wrap; saturation and brightness shifts are relative (-1 removes).
    public func adjusting(hue hueShift: Double, saturation saturationShift: Double, brightness brightnessShift: Double) -> InkColor {
        var h = hue + hueShift
        h -= h.rounded(.down)
        return InkColor(hue: h, saturation: saturation * (1 + saturationShift),
                        brightness: brightness * (1 + brightnessShift), alpha: alpha)
    }

    public var desaturated: InkColor { adjusting(hue: 0, saturation: -1, brightness: 0) }

    /// Linear interpolation in RGB.
    public func blended(with other: InkColor, fraction: Double) -> InkColor {
        let a = rgb, b = other.rgb
        func mix(_ x: Double, _ y: Double) -> Double { (1 - fraction) * x + fraction * y }
        return InkColor(red: mix(a.red, b.red), green: mix(a.green, b.green), blue: mix(a.blue, b.blue),
                        alpha: mix(alpha, other.alpha))
    }
}

public struct GradientStop: Hashable, Sendable, Codable {
    public var color: InkColor
    public var ratio: Double

    public init(color: InkColor, ratio: Double) {
        self.color = color
        self.ratio = min(1, max(0, ratio))
    }
}

public struct InkGradient: Hashable, Sendable, Codable {
    public enum Kind: String, Hashable, Sendable, Codable, CaseIterable {
        case linear, radial
    }

    public var kind: Kind
    /// Always sorted by ratio.
    public private(set) var stops: [GradientStop]

    public init(kind: Kind = .linear, stops: [GradientStop]) {
        self.kind = kind
        self.stops = stops.isEmpty ? [GradientStop(color: .black, ratio: 0)] : stops.sorted { $0.ratio < $1.ratio }
    }

    public static let `default` = InkGradient(stops: [
        GradientStop(color: .black, ratio: 0), GradientStop(color: .white, ratio: 1),
    ])

    public func replacingStops(_ stops: [GradientStop]) -> InkGradient { InkGradient(kind: kind, stops: stops) }

    public func color(at ratio: Double) -> InkColor {
        let ratio = min(1, max(0, ratio))
        var previous: GradientStop?
        for stop in stops {
            if stop.ratio > ratio {
                guard let previous else { return stop.color }
                let fraction = (ratio - previous.ratio) / (stop.ratio - previous.ratio)
                return previous.color.blended(with: stop.color, fraction: fraction)
            }
            previous = stop
        }
        return stops[stops.count - 1].color
    }

    /// Adds a stop coloured to match the gradient at that position.
    public func addingStop(at ratio: Double) -> InkGradient {
        replacingStops(stops + [GradientStop(color: color(at: ratio), ratio: ratio)])
    }

    public func removingStop(at index: Int) -> InkGradient {
        guard stops.count > 2, stops.indices.contains(index) else { return self }
        var copy = stops
        copy.remove(at: index)
        return replacingStops(copy)
    }

    public func distributedEvenly() -> InkGradient {
        guard stops.count > 1 else { return self }
        let step = 1.0 / Double(stops.count - 1)
        return replacingStops(stops.enumerated().map { GradientStop(color: $1.color, ratio: Double($0) * step) })
    }

    public func reversed() -> InkGradient {
        replacingStops(stops.map { GradientStop(color: $0.color, ratio: 1 - $0.ratio) })
    }

    public func mapColors(_ transform: (InkColor) -> InkColor) -> InkGradient {
        replacingStops(stops.map { GradientStop(color: transform($0.color), ratio: $0.ratio) })
    }
}
