import Foundation

/// An axis-aligned rectangle. Width and height are never negative when built
/// through the initializers. "No bounds" is expressed as `nil`.
public struct Rect: Hashable, Sendable, Codable {
    public var origin: Vec2
    public var size: Size2

    public init(origin: Vec2, size: Size2) {
        self.init(x: origin.x, y: origin.y, width: size.width, height: size.height)
    }

    public init(x: Double, y: Double, width: Double, height: Double) {
        origin = Vec2(width < 0 ? x + width : x, height < 0 ? y + height : y)
        size = Size2(abs(width), abs(height))
    }

    public init(_ a: Vec2, _ b: Vec2) {
        origin = Vec2(min(a.x, b.x), min(a.y, b.y))
        size = Size2(abs(a.x - b.x), abs(a.y - b.y))
    }

    public static let zero = Rect(x: 0, y: 0, width: 0, height: 0)

    public var width: Double { size.width }
    public var height: Double { size.height }
    public var minX: Double { origin.x }
    public var minY: Double { origin.y }
    public var maxX: Double { origin.x + size.width }
    public var maxY: Double { origin.y + size.height }
    public var midX: Double { origin.x + size.width / 2 }
    public var midY: Double { origin.y + size.height / 2 }
    public var center: Vec2 { Vec2(midX, midY) }
    public var area: Double { width * height }
    public var isEmpty: Bool { width <= 0 || height <= 0 }

    /// Corners in clockwise order for a y-down coordinate system, starting top left.
    public var corners: [Vec2] {
        [Vec2(minX, minY), Vec2(maxX, minY), Vec2(maxX, maxY), Vec2(minX, maxY)]
    }

    public func contains(_ p: Vec2) -> Bool {
        p.x >= minX && p.x <= maxX && p.y >= minY && p.y <= maxY
    }

    public func contains(_ r: Rect) -> Bool {
        r.minX >= minX && r.maxX <= maxX && r.minY >= minY && r.maxY <= maxY
    }

    /// Touching edges count as intersecting, so that zero-height lines are found.
    public func intersects(_ r: Rect) -> Bool {
        r.minX <= maxX && r.maxX >= minX && r.minY <= maxY && r.maxY >= minY
    }

    public func union(_ r: Rect) -> Rect {
        Rect(Vec2(min(minX, r.minX), min(minY, r.minY)), Vec2(max(maxX, r.maxX), max(maxY, r.maxY)))
    }

    public func union(_ p: Vec2) -> Rect { union(Rect(origin: p, size: .zero)) }

    public func intersection(_ r: Rect) -> Rect? {
        guard intersects(r) else { return nil }
        return Rect(Vec2(max(minX, r.minX), max(minY, r.minY)), Vec2(min(maxX, r.maxX), min(maxY, r.maxY)))
    }

    public func insetBy(_ dx: Double, _ dy: Double) -> Rect {
        let w = max(0, width - 2 * dx)
        let h = max(0, height - 2 * dy)
        return Rect(x: midX - w / 2, y: midY - h / 2, width: w, height: h)
    }

    public func expanded(by d: Double) -> Rect {
        Rect(x: minX - d, y: minY - d, width: width + 2 * d, height: height + 2 * d)
    }

    public func offsetBy(_ delta: Vec2) -> Rect { Rect(origin: origin + delta, size: size) }

    // Inlinable so that other modules get loops made for their sequences; the
    // unspecialized ones look types up at run time for every element.
    @inlinable
    public static func bounding<S: Sequence>(_ points: S) -> Rect? where S.Element == Vec2 {
        var result: Rect?
        for p in points { result = result?.union(p) ?? Rect(origin: p, size: .zero) }
        return result
    }

    @inlinable
    public static func union<S: Sequence>(_ rects: S) -> Rect? where S.Element == Rect? {
        var result: Rect?
        for case let r? in rects { result = result?.union(r) ?? r }
        return result
    }

    public static func union(_ a: Rect?, _ b: Rect?) -> Rect? {
        guard let a else { return b }
        guard let b else { return a }
        return a.union(b)
    }
}
