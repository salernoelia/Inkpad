import Foundation

/// Generators for the shape tools. Node layouts match the legacy app so that
/// imported and newly drawn shapes edit the same way.
extension PathData {
    /// Handle length for approximating a quarter circle.
    public static let circleFactor = 0.5522847498307936

    public static func rectangle(_ rect: Rect) -> PathData {
        PathData(points: rect.corners, closed: true)
    }

    public static func roundedRectangle(_ rect: Rect, cornerRadius: Double) -> PathData {
        let radius = min(cornerRadius, rect.width / 2, rect.height / 2)
        guard radius > 0 else { return rectangle(rect) }

        let h = Vec2(radius, 0)
        let v = Vec2(0, radius)
        let dx = Vec2(radius * circleFactor, 0)
        let dy = Vec2(0, radius * circleFactor)
        let ul = Vec2(rect.minX, rect.minY)
        let ur = Vec2(rect.maxX, rect.minY)
        let lr = Vec2(rect.maxX, rect.maxY)
        let ll = Vec2(rect.minX, rect.maxY)

        func inward(_ p: Vec2, _ d: Vec2) -> BezierNode { BezierNode(inPoint: p + d, anchor: p, outPoint: p) }
        func outward(_ p: Vec2, _ d: Vec2) -> BezierNode { BezierNode(inPoint: p, anchor: p, outPoint: p + d) }

        return PathData(nodes: [
            inward(ul + h, -dx), outward(ur - h, dx),
            inward(ur + v, -dy), outward(lr - v, dy),
            inward(lr - h, dx), outward(ll + h, -dx),
            inward(ll - v, dy), outward(ul + v, -dy),
        ], closed: true)
    }

    public static func oval(in rect: Rect) -> PathData {
        let dx = Vec2((rect.maxX - rect.midX) * circleFactor, 0)
        let dy = Vec2(0, (rect.maxY - rect.midY) * circleFactor)
        let left = Vec2(rect.minX, rect.midY)
        let top = Vec2(rect.midX, rect.minY)
        let right = Vec2(rect.maxX, rect.midY)
        let bottom = Vec2(rect.midX, rect.maxY)
        return PathData(nodes: [
            BezierNode(inPoint: left + dy, anchor: left, outPoint: left - dy),
            BezierNode(inPoint: top - dx, anchor: top, outPoint: top + dx),
            BezierNode(inPoint: right - dy, anchor: right, outPoint: right + dy),
            BezierNode(inPoint: bottom + dx, anchor: bottom, outPoint: bottom - dx),
        ], closed: true)
    }

    public static func line(from a: Vec2, to b: Vec2) -> PathData {
        PathData(points: [a, b], closed: false)
    }

    /// Regular polygon with one vertex at `vertex`.
    public static func polygon(center: Vec2, vertex: Vec2, sides: Int) -> PathData {
        let n = max(3, sides)
        let radius = center.distance(to: vertex)
        let offset = (vertex - center).angle
        let step = 2 * Double.pi / Double(n)
        return PathData(points: (0..<n).map { center + .polar(radius: radius, angle: step * Double($0) + offset) }, closed: true)
    }

    /// Ratio at which opposite edges of a star line up, for more than four points.
    public static func starRatio(_ ratio: Double, points: Int) -> Double {
        let kappa = 2 * Double.pi / Double(points)
        let optimal = cos(kappa) / cos(kappa / 2)
        if points > 4, ratio / optimal > 0.95, ratio / optimal < 1.05 { return optimal }
        return ratio
    }

    public static func star(center: Vec2, tip: Vec2, points: Int, innerRatio: Double) -> PathData {
        let n = max(3, points)
        let outer = center.distance(to: tip)
        let inner = outer * starRatio(innerRatio, points: n)
        let offset = (tip - center).angle
        let step = Double.pi / Double(n)
        let vertices = (0..<(n * 2)).map { (i: Int) -> Vec2 in
            let radius = i % 2 == 0 ? outer : inner
            return center + Vec2.polar(radius: radius, angle: step * Double(i) + offset)
        }
        return PathData(points: vertices, closed: true)
    }

    /// Logarithmic spiral ending at `end`. `decay` is a percentage.
    public static func spiral(center: Vec2, end: Vec2, decay: Double) -> PathData {
        let radius = center.distance(to: end)
        let offset = (end - center).angle + Double.pi
        let segments = 20
        let quarter = Double.pi / 4
        let b = 1 - decay / 100
        let a = radius / exp(b * Double(segments) * quarter)
        let nodes = (0...segments).map { i -> BezierNode in
            let t = Double(i) * quarter
            let f = a * exp(b * t)
            let p = Vec2(f * cos(t), f * sin(t))
            let d = Vec2(f * (b * cos(t) - sin(t)), f * (cos(t) + b * sin(t)))
            let third = d * (quarter / 3)
            return BezierNode(inPoint: p - third, anchor: p, outPoint: p + third)
        }
        let placement = Transform.rotation(offset).concatenating(.translation(center))
        return PathData(nodes: nodes, closed: false).transformed(placement)
    }

    /// Rectangle spanned by a drag, optionally forced square.
    public static func dragRect(from a: Vec2, to b: Vec2, square: Bool) -> Rect {
        guard square else { return Rect(a, b) }
        let delta = b - a
        let side = max(abs(delta.x), abs(delta.y))
        return Rect(a, a + Vec2(delta.x < 0 ? -side : side, delta.y < 0 ? -side : side))
    }
}
