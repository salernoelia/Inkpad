import Foundation

/// A smooth map of the plane onto itself.
public protocol PointField: Sendable {
    func map(_ p: Vec2) -> Vec2
    /// Half the distance over which slopes are measured.
    var step: Double { get }
    /// The linear part of the map around `p`; the translation is left at zero.
    func jacobian(at p: Vec2) -> Transform
}

extension PointField {
    public func jacobian(at p: Vec2) -> Transform {
        let h = step
        let x = (map(Vec2(p.x + h, p.y)) - map(Vec2(p.x - h, p.y))) / (2 * h)
        let y = (map(Vec2(p.x, p.y + h)) - map(Vec2(p.x, p.y - h))) / (2 * h)
        return Transform(a: x.x, b: x.y, c: y.x, d: y.y, tx: 0, ty: 0)
    }

    /// The affine map that agrees with the field around `p`. Nil where the
    /// field collapses.
    public func affine(at p: Vec2) -> Transform? {
        let linear = jacobian(at: p)
        guard abs(linear.determinant) > 1e-6, linear.a.isFinite, linear.b.isFinite, linear.c.isFinite, linear.d.isFinite
        else { return nil }
        return Transform.translation(-p).concatenating(linear).concatenating(.translation(map(p)))
    }
}

/// Bends outlines through a field. Moving only the control points would give the
/// wrong curve, so segments are split until each piece follows the field.
public struct PathResampler: Sendable {
    /// Largest distance between the result and the true image of the outline.
    public var tolerance: Double
    public var maximumDepth: Int
    /// Most nodes to make over the life of the resampler.
    public var budget: Int
    public private(set) var made = 0

    public var isExhausted: Bool { made > budget }

    public init(tolerance: Double, maximumDepth: Int = 7, budget: Int = .max) {
        self.tolerance = tolerance
        self.maximumDepth = maximumDepth
        self.budget = budget
    }

    /// Uneven, so that a wave or a mesh whose period divides the segment cannot
    /// hide between the samples.
    private static let samples = [0.16, 0.38, 0.61, 0.85]

    private struct End {
        var point: Vec2
        var linear: Transform
    }

    public mutating func deform<F: PointField>(_ path: PathData, by field: F) -> PathData {
        guard let first = path.nodes.first else { return path }
        var start = End(point: field.map(first.anchor), linear: field.jacobian(at: first.anchor))
        let opening = start
        var nodes: [BezierNode] = []
        nodes.reserveCapacity(path.nodes.count * 2)
        nodes.append(BezierNode(inPoint: start.point + start.linear.applyVector(first.inPoint - first.anchor),
                                anchor: start.point, outPoint: start.point))
        let count = path.segmentCount
        for i in 0..<count {
            let segment = path.segment(i)
            let closes = path.closed && i == count - 1
            let end = closes ? opening : End(point: field.map(segment.p1), linear: field.jacobian(at: segment.p1))
            if segment.isLine {
                line(segment, start, end, field, &nodes)
            } else {
                curve(segment, start, end, field, 0, &nodes)
            }
            start = end
        }
        if path.closed, count > 0 {
            let last = nodes.removeLast()
            nodes[0].inPoint = last.inPoint
        } else if let last = path.nodes.last {
            nodes[nodes.count - 1].outPoint = start.point + start.linear.applyVector(last.outPoint - last.anchor)
        }
        made += nodes.count
        return PathData(nodes: nodes, closed: path.closed)
    }

    private func append(_ c1: Vec2, _ c2: Vec2, _ p1: Vec2, to nodes: inout [BezierNode]) {
        nodes[nodes.count - 1].outPoint = c1
        nodes.append(BezierNode(inPoint: c2, anchor: p1, outPoint: p1))
    }

    /// Lines the field leaves straight keep their handles retracted.
    private func line<F: PointField>(_ s: BezierSegment, _ a: End, _ b: End, _ field: F, _ nodes: inout [BezierNode]) {
        let chord = b.point - a.point
        let length = chord.lengthSquared
        let straight = Self.samples.allSatisfy { t in
            let p = field.map(s.p0.lerp(to: s.p1, t))
            let along = length > 0 ? min(1, max(0, (p - a.point).dot(chord) / length)) : 0
            return p.distance(to: a.point + chord * along) <= tolerance
        }
        if straight {
            append(a.point, b.point, b.point, to: &nodes)
        } else {
            let third = (s.p1 - s.p0) / 3
            curve(BezierSegment(p0: s.p0, c1: s.p0 + third, c2: s.p1 - third, p1: s.p1), a, b, field, 0, &nodes)
        }
    }

    private func curve<F: PointField>(_ s: BezierSegment, _ a: End, _ b: End, _ field: F, _ depth: Int,
                                      _ nodes: inout [BezierNode]) {
        let bent = BezierSegment(p0: a.point, c1: a.point + a.linear.applyVector(s.c1 - s.p0),
                                 c2: b.point + b.linear.applyVector(s.c2 - s.p1), p1: b.point)
        let limit = tolerance * tolerance
        let close = Self.samples.allSatisfy { t in
            (bent.point(at: t) - field.map(s.point(at: t))).lengthSquared <= limit
        }
        if close {
            append(bent.c1, bent.c2, bent.p1, to: &nodes)
            return
        }
        guard depth < maximumDepth, made + nodes.count <= budget else {
            // Slopes are not to be trusted here, for instance at the centre of a
            // fisheye. A short straight piece never spikes.
            let third = (b.point - a.point) / 3
            append(a.point + third, b.point - third, b.point, to: &nodes)
            return
        }
        let (left, right) = s.split(at: 0.5)
        let middle = End(point: field.map(left.p1), linear: field.jacobian(at: left.p1))
        curve(left, a, middle, field, depth + 1, &nodes)
        curve(right, middle, b, field, depth + 1, &nodes)
    }
}
