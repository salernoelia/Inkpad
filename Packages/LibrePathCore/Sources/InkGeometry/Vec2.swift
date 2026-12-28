import Foundation

/// A point or vector in document space.
public struct Vec2: Hashable, Sendable, Codable {
    public var x: Double
    public var y: Double

    public init(_ x: Double, _ y: Double) {
        self.x = x
        self.y = y
    }

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }

    public static let zero = Vec2(0, 0)

    public static func + (a: Vec2, b: Vec2) -> Vec2 { Vec2(a.x + b.x, a.y + b.y) }
    public static func - (a: Vec2, b: Vec2) -> Vec2 { Vec2(a.x - b.x, a.y - b.y) }
    public static prefix func - (a: Vec2) -> Vec2 { Vec2(-a.x, -a.y) }
    public static func * (a: Vec2, s: Double) -> Vec2 { Vec2(a.x * s, a.y * s) }
    public static func * (s: Double, a: Vec2) -> Vec2 { a * s }
    public static func / (a: Vec2, s: Double) -> Vec2 { Vec2(a.x / s, a.y / s) }
    public static func += (a: inout Vec2, b: Vec2) { a = a + b }
    public static func -= (a: inout Vec2, b: Vec2) { a = a - b }

    public var length: Double { (x * x + y * y).squareRoot() }
    public var lengthSquared: Double { x * x + y * y }
    public var angle: Double { atan2(y, x) }
    public var isFinite: Bool { x.isFinite && y.isFinite }

    /// Unit vector in the same direction, or zero for a zero vector.
    public var normalized: Vec2 {
        let l = length
        return l > 0 ? self / l : .zero
    }

    public func distance(to other: Vec2) -> Double { (other - self).length }
    public func dot(_ other: Vec2) -> Double { x * other.x + y * other.y }
    public func cross(_ other: Vec2) -> Double { x * other.y - y * other.x }

    public func lerp(to other: Vec2, _ t: Double) -> Vec2 {
        Vec2(x + (other.x - x) * t, y + (other.y - y) * t)
    }

    public static func midpoint(_ a: Vec2, _ b: Vec2) -> Vec2 { a.lerp(to: b, 0.5) }

    public static func polar(radius: Double, angle: Double) -> Vec2 {
        Vec2(cos(angle) * radius, sin(angle) * radius)
    }

    /// Snaps the direction to the nearest multiple of 45 degrees, keeping the length.
    public var constrainedTo45Degrees: Vec2 {
        let step = Double.pi / 4
        return .polar(radius: length, angle: (angle / step).rounded() * step)
    }

    public func approximatelyEquals(_ other: Vec2, tolerance: Double = 1e-6) -> Bool {
        abs(x - other.x) <= tolerance && abs(y - other.y) <= tolerance
    }

    /// True when the three points lie on one line.
    public static func collinear(_ a: Vec2, _ b: Vec2, _ c: Vec2, tolerance: Double = 1e-3) -> Bool {
        let ab = b - a
        let ac = c - a
        let scale = max(ab.length, ac.length)
        guard scale > 0 else { return true }
        return abs(ab.cross(ac)) / scale < tolerance
    }
}

public struct Size2: Hashable, Sendable, Codable {
    public var width: Double
    public var height: Double

    public init(_ width: Double, _ height: Double) {
        self.width = width
        self.height = height
    }

    public init(width: Double, height: Double) {
        self.width = width
        self.height = height
    }

    public static let zero = Size2(0, 0)
}
