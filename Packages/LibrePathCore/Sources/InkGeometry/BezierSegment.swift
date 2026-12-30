import Foundation

/// A cubic Bézier segment. A straight line has `c1 == p0` and `c2 == p1`.
public struct BezierSegment: Hashable, Sendable {
    public var p0, c1, c2, p1: Vec2

    public init(p0: Vec2, c1: Vec2, c2: Vec2, p1: Vec2) {
        self.p0 = p0
        self.c1 = c1
        self.c2 = c2
        self.p1 = p1
    }

    public init(line a: Vec2, _ b: Vec2) {
        self.init(p0: a, c1: a, c2: b, p1: b)
    }

    /// True when both handles are retracted.
    public var isLine: Bool { c1 == p0 && c2 == p1 }

    /// True when the control points lie on the chord.
    public var isStraight: Bool {
        isLine || (Vec2.collinear(p0, c1, p1) && Vec2.collinear(p0, c2, p1))
    }

    public var isFinite: Bool { p0.isFinite && c1.isFinite && c2.isFinite && p1.isFinite }

    public func point(at t: Double) -> Vec2 {
        let u = 1 - t
        let w0 = u * u * u
        let w1 = 3 * u * u * t
        let w2 = 3 * u * t * t
        let w3 = t * t * t
        return Vec2(
            w0 * p0.x + w1 * c1.x + w2 * c2.x + w3 * p1.x,
            w0 * p0.y + w1 * c1.y + w2 * c2.y + w3 * p1.y
        )
    }

    public func derivative(at t: Double) -> Vec2 {
        let u = 1 - t
        return (c1 - p0) * (3 * u * u) + (c2 - c1) * (6 * u * t) + (p1 - c2) * (3 * t * t)
    }

    public func secondDerivative(at t: Double) -> Vec2 {
        (c2 - c1 * 2 + p0) * (6 * (1 - t)) + (p1 - c2 * 2 + c1) * (6 * t)
    }

    /// Unit tangent. Falls back to neighbouring points when the derivative vanishes.
    public func tangent(at t: Double) -> Vec2 {
        let d = derivative(at: t)
        if d.length > 1e-9 { return d.normalized }
        let near = derivative(at: t < 0.5 ? t + 1e-4 : t - 1e-4)
        if near.length > 1e-12 { return near.normalized }
        return (p1 - p0).normalized
    }

    /// Signed curvature, with the sign convention used by text-on-path layout.
    public func curvature(at t: Double) -> Double {
        if isStraight { return 0 }
        let d1 = derivative(at: t)
        let d2 = secondDerivative(at: t)
        let denom = pow(d1.lengthSquared, 1.5)
        guard denom > 1e-12 else { return 0 }
        return -d1.cross(d2) / denom
    }

    /// Splits at `t` using de Casteljau. Lines stay lines.
    public func split(at t: Double) -> (BezierSegment, BezierSegment) {
        if isLine {
            // Keep the handles retracted instead of producing collinear ones.
            let m = point(at: t)
            return (BezierSegment(line: p0, m), BezierSegment(line: m, p1))
        }
        let a = p0.lerp(to: c1, t)
        let b = c1.lerp(to: c2, t)
        let c = c2.lerp(to: p1, t)
        let d = a.lerp(to: b, t)
        let e = b.lerp(to: c, t)
        let f = d.lerp(to: e, t)
        return (BezierSegment(p0: p0, c1: a, c2: d, p1: f), BezierSegment(p0: f, c1: e, c2: c, p1: p1))
    }

    public func reversed() -> BezierSegment { BezierSegment(p0: p1, c1: c2, c2: c1, p1: p0) }

    public func transformed(_ t: Transform) -> BezierSegment {
        BezierSegment(p0: t.apply(p0), c1: t.apply(c1), c2: t.apply(c2), p1: t.apply(p1))
    }

    public var controlBounds: Rect { Rect.bounding([p0, c1, c2, p1])! }

    /// Tight bounds, found from the roots of the derivative.
    public var bounds: Rect {
        var box = Rect(p0, p1)
        // A curve stays inside the hull of its control points, so handles within
        // the box of the ends cannot widen it.
        if isLine || (box.contains(c1) && box.contains(c2)) { return box }
        include(rootsOf: p0.x, c1.x, c2.x, p1.x, in: &box)
        include(rootsOf: p0.y, c1.y, c2.y, p1.y, in: &box)
        return box
    }

    /// Widens `box` to the points where one coordinate turns around.
    private func include(rootsOf v0: Double, _ v1: Double, _ v2: Double, _ v3: Double, in box: inout Rect) {
        let a = -v0 + 3 * v1 - 3 * v2 + v3
        let b = 2 * (v0 - 2 * v1 + v2)
        let c = v1 - v0
        func include(_ t: Double) {
            if t > 0 && t < 1 { box = box.union(point(at: t)) }
        }
        if abs(a) < 1e-12 {
            if abs(b) > 1e-12 { include(-c / b) }
        } else {
            let disc = b * b - 4 * a * c
            if disc >= 0 {
                let s = disc.squareRoot()
                include((-b + s) / (2 * a))
                include((-b - s) / (2 * a))
            }
        }
    }

    public func isFlat(tolerance: Double) -> Bool {
        if isLine { return true }
        let chord = p1 - p0
        let len2 = chord.lengthSquared
        if len2 < 1e-18 {
            return max(c1.distance(to: p0), c2.distance(to: p0)) <= tolerance
        }
        let d1 = abs((c1 - p1).cross(chord))
        let d2 = abs((c2 - p1).cross(chord))
        guard (d1 + d2) * (d1 + d2) <= tolerance * tolerance * len2 else { return false }
        // Handles that stick out past the ends would be missed by the distance test.
        let t1 = (c1 - p0).dot(chord) / len2
        let t2 = (c2 - p0).dot(chord) / len2
        return t1 > -0.01 && t1 < 1.01 && t2 > -0.01 && t2 < 1.01
    }

    /// Appends the flattened polyline, excluding `p0`, to `points`.
    public func flatten(tolerance: Double, into points: inout [Vec2], depth: Int = 0) {
        if depth >= 18 || isFlat(tolerance: tolerance) {
            points.append(p1)
            return
        }
        let a = p0.lerp(to: c1, 0.5)
        let b = c1.lerp(to: c2, 0.5)
        let c = c2.lerp(to: p1, 0.5)
        let d = a.lerp(to: b, 0.5)
        let e = b.lerp(to: c, 0.5)
        let f = d.lerp(to: e, 0.5)
        BezierSegment(p0: p0, c1: a, c2: d, p1: f).flatten(tolerance: tolerance, into: &points, depth: depth + 1)
        BezierSegment(p0: f, c1: e, c2: c, p1: p1).flatten(tolerance: tolerance, into: &points, depth: depth + 1)
    }

    public func flattened(tolerance: Double) -> [Vec2] {
        var points = [p0]
        flatten(tolerance: tolerance, into: &points)
        return points
    }

    // MARK: Arc length

    private static let gaussNodes: [(Double, Double)] = [
        (-0.1488743389816312, 0.2955242247147529), (0.1488743389816312, 0.2955242247147529),
        (-0.4333953941292472, 0.2692667193099963), (0.4333953941292472, 0.2692667193099963),
        (-0.6794095682990244, 0.2190863625159820), (0.6794095682990244, 0.2190863625159820),
        (-0.8650633666889845, 0.1494513491505806), (0.8650633666889845, 0.1494513491505806),
        (-0.9739065285171717, 0.0666713443086881), (0.9739065285171717, 0.0666713443086881),
    ]

    /// Arc length from 0 to `t`.
    public func length(upTo t: Double) -> Double {
        if isLine { return p0.distance(to: p1) * lineFraction(t) }
        let half = t / 2
        var sum = 0.0
        for (x, w) in Self.gaussNodes {
            sum += w * derivative(at: half * x + half).length
        }
        return sum * half
    }

    public var length: Double { isLine ? p0.distance(to: p1) : length(upTo: 1) }

    // A retracted-handle cubic moves along the chord as 3t² - 2t³, not linearly.
    private func lineFraction(_ t: Double) -> Double { t * t * (3 - 2 * t) }

    /// Parameter at the given distance along the curve.
    public func parameter(atDistance distance: Double) -> Double {
        let total = length
        if distance <= 0 || total <= 0 { return 0 }
        if distance >= total { return 1 }
        var lo = 0.0
        var hi = 1.0
        for _ in 0..<40 {
            let mid = (lo + hi) / 2
            if length(upTo: mid) < distance { lo = mid } else { hi = mid }
        }
        return (lo + hi) / 2
    }

    // MARK: Queries

    public struct Nearest: Hashable, Sendable {
        public var t: Double
        public var point: Vec2
        public var distance: Double
    }

    /// Closest point on the segment: coarse sampling followed by refinement.
    public func nearest(to target: Vec2) -> Nearest {
        if isLine {
            let chord = p1 - p0
            let len2 = chord.lengthSquared
            let s = len2 > 0 ? min(1, max(0, (target - p0).dot(chord) / len2)) : 0
            let p = p0.lerp(to: p1, s)
            // Invert 3t² - 2t³ so that `t` is the curve parameter.
            let t = 0.5 - sin(asin(1 - 2 * s) / 3)
            return Nearest(t: t, point: p, distance: p.distance(to: target))
        }
        let samples = 24
        var bestT = 0.0
        var best = Double.infinity
        for i in 0...samples {
            let t = Double(i) / Double(samples)
            let d = point(at: t).distance(to: target)
            if d < best {
                best = d
                bestT = t
            }
        }
        var step = 1.0 / Double(samples)
        for _ in 0..<24 {
            step /= 2
            for t in [bestT - step, bestT + step] where t >= 0 && t <= 1 {
                let d = point(at: t).distance(to: target)
                if d < best {
                    best = d
                    bestT = t
                }
            }
        }
        return Nearest(t: bestT, point: point(at: bestT), distance: best)
    }

    /// First point, walking from `p0`, that is at least `distance` from `origin`.
    public func firstPoint(distantFrom origin: Vec2, by distance: Double) -> (point: Vec2, t: Double)? {
        let samples = 64
        var previous = 0.0
        if p0.distance(to: origin) >= distance { return (p0, 0) }
        for i in 1...samples {
            let t = Double(i) / Double(samples)
            if point(at: t).distance(to: origin) >= distance {
                var lo = previous
                var hi = t
                for _ in 0..<40 {
                    let mid = (lo + hi) / 2
                    if point(at: mid).distance(to: origin) < distance { lo = mid } else { hi = mid }
                }
                return (point(at: hi), hi)
            }
            previous = t
        }
        return nil
    }

    /// True when any part of the curve lies inside or crosses `rect`.
    public func intersects(_ rect: Rect) -> Bool {
        guard controlBounds.intersects(rect) else { return false }
        if rect.contains(p0) || rect.contains(p1) { return true }
        let points = flattened(tolerance: max(0.05, min(rect.width, rect.height) / 50))
        for i in 1..<points.count where Self.segment(points[i - 1], points[i], intersects: rect) {
            return true
        }
        return false
    }

    /// Liang–Barsky clip test.
    static func segment(_ a: Vec2, _ b: Vec2, intersects rect: Rect) -> Bool {
        var t0 = 0.0
        var t1 = 1.0
        let d = b - a
        for (p, q) in [(-d.x, a.x - rect.minX), (d.x, rect.maxX - a.x), (-d.y, a.y - rect.minY), (d.y, rect.maxY - a.y)] {
            if p == 0 {
                if q < 0 { return false }
            } else {
                let r = q / p
                if p < 0 { t0 = max(t0, r) } else { t1 = min(t1, r) }
                if t0 > t1 { return false }
            }
        }
        return true
    }

    /// Intersection points with another segment, found on the flattened outlines.
    public func intersections(with other: BezierSegment, tolerance: Double = 0.05) -> [Vec2] {
        guard controlBounds.intersects(other.controlBounds) else { return [] }
        let a = flattened(tolerance: tolerance)
        let b = other.flattened(tolerance: tolerance)
        var result: [Vec2] = []
        for i in 1..<a.count {
            for j in 1..<b.count {
                if let p = Self.lineIntersection(a[i - 1], a[i], b[j - 1], b[j]),
                   !result.contains(where: { $0.distance(to: p) < tolerance * 4 }) {
                    result.append(p)
                }
            }
        }
        return result
    }

    public static func lineIntersection(_ p: Vec2, _ p2: Vec2, _ q: Vec2, _ q2: Vec2) -> Vec2? {
        let r = p2 - p
        let s = q2 - q
        let denom = r.cross(s)
        guard abs(denom) > 1e-12 else { return nil }
        let t = (q - p).cross(s) / denom
        let u = (q - p).cross(r) / denom
        guard t >= -1e-9, t <= 1 + 1e-9, u >= -1e-9, u <= 1 + 1e-9 else { return nil }
        return p + r * t
    }
}
