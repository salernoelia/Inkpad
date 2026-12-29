import Foundation

/// A 2D affine transform with the same layout and composition order as
/// `CGAffineTransform`: `x' = a·x + c·y + tx`, `y' = b·x + d·y + ty`.
public struct Transform: Hashable, Sendable, Codable {
    public var a, b, c, d, tx, ty: Double

    public init(a: Double, b: Double, c: Double, d: Double, tx: Double, ty: Double) {
        self.a = a
        self.b = b
        self.c = c
        self.d = d
        self.tx = tx
        self.ty = ty
    }

    public static let identity = Transform(a: 1, b: 0, c: 0, d: 1, tx: 0, ty: 0)

    public static func translation(_ x: Double, _ y: Double) -> Transform {
        Transform(a: 1, b: 0, c: 0, d: 1, tx: x, ty: y)
    }

    public static func translation(_ v: Vec2) -> Transform { translation(v.x, v.y) }

    public static func scale(_ sx: Double, _ sy: Double) -> Transform {
        Transform(a: sx, b: 0, c: 0, d: sy, tx: 0, ty: 0)
    }

    public static func rotation(_ angle: Double) -> Transform {
        let s = sin(angle)
        let c = cos(angle)
        return Transform(a: c, b: s, c: -s, d: c, tx: 0, ty: 0)
    }

    /// Scales about `pivot`.
    public static func scale(_ sx: Double, _ sy: Double, around pivot: Vec2) -> Transform {
        translation(-pivot.x, -pivot.y).concatenating(scale(sx, sy)).concatenating(translation(pivot))
    }

    /// Rotates about `pivot`.
    public static func rotation(_ angle: Double, around pivot: Vec2) -> Transform {
        translation(-pivot.x, -pivot.y).concatenating(rotation(angle)).concatenating(translation(pivot))
    }

    /// The transform that applies `self` first and `other` second.
    public func concatenating(_ other: Transform) -> Transform {
        Transform(
            a: a * other.a + b * other.c,
            b: a * other.b + b * other.d,
            c: c * other.a + d * other.c,
            d: c * other.b + d * other.d,
            tx: tx * other.a + ty * other.c + other.tx,
            ty: tx * other.b + ty * other.d + other.ty
        )
    }

    public func translatedBy(_ x: Double, _ y: Double) -> Transform {
        Transform.translation(x, y).concatenating(self)
    }

    public func scaledBy(_ x: Double, _ y: Double) -> Transform {
        Transform.scale(x, y).concatenating(self)
    }

    public func rotated(by angle: Double) -> Transform {
        Transform.rotation(angle).concatenating(self)
    }

    public var determinant: Double { a * d - b * c }

    public func inverted() -> Transform? {
        let det = determinant
        guard abs(det) > 1e-12 else { return nil }
        return Transform(
            a: d / det,
            b: -b / det,
            c: -c / det,
            d: a / det,
            tx: (c * ty - d * tx) / det,
            ty: (b * tx - a * ty) / det
        )
    }

    public var isIdentity: Bool { self == .identity }

    public func apply(_ p: Vec2) -> Vec2 {
        Vec2(a * p.x + c * p.y + tx, b * p.x + d * p.y + ty)
    }

    /// Applies only the linear part, for direction vectors.
    public func applyVector(_ v: Vec2) -> Vec2 {
        Vec2(a * v.x + c * v.y, b * v.x + d * v.y)
    }

    /// Bounding box of the transformed rectangle.
    public func apply(_ r: Rect) -> Rect {
        Rect.bounding(r.corners.map(apply))!
    }
}
