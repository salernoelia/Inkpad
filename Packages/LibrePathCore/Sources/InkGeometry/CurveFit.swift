import Foundation

/// Least-squares Bézier fitting after Philip J. Schneider, "An Algorithm for
/// Automatically Fitting Digitized Curves", Graphics Gems, 1990.
public enum CurveFit {
    /// Fits cubic segments to `points` within `error` document units.
    public static func segments(for points: [Vec2], error: Double) -> [BezierSegment] {
        var cleaned: [Vec2] = []
        cleaned.reserveCapacity(points.count)
        for p in points where p.isFinite && (cleaned.last.map { $0.distance(to: p) > 1e-9 } ?? true) {
            cleaned.append(p)
        }
        guard cleaned.count > 1 else { return [] }
        let tHat1 = (cleaned[1] - cleaned[0]).normalized
        let tHat2 = (cleaned[cleaned.count - 2] - cleaned[cleaned.count - 1]).normalized
        var result: [BezierSegment] = []
        fit(cleaned[...], tHat1, tHat2, max(error, 1e-3), &result, depth: 0)
        return result
    }

    /// The same with given directions at the ends, both pointing into the curve.
    public static func segments(for points: [Vec2], error: Double, startTangent: Vec2, endTangent: Vec2) -> [BezierSegment] {
        guard points.count > 1 else { return [] }
        var result: [BezierSegment] = []
        fit(points[...], startTangent, endTangent, max(error, 1e-4), &result, depth: 0)
        return result
    }

    /// The one cubic that leaves the first point along `startTangent` and arrives from `endTangent`,
    /// or nil when no such curve stays within `error` of every point. Both tangents point into the curve.
    static func segment(for points: ArraySlice<Vec2>, error: Double, startTangent: Vec2, endTangent: Vec2) -> BezierSegment? {
        let points = Array(points)
        guard let first = points.first, let last = points.last, points.count > 1 else { return nil }
        guard points.count > 2 else {
            let reach = first.distance(to: last) / 3
            return BezierSegment(p0: first, c1: first + startTangent * reach, c2: last + endTangent * reach, p1: last)
        }
        let limit = error * error
        // Handles longer than the points they follow would loop or bulge between them.
        let longest = zip(points, points.dropFirst()).reduce(0) { $0 + $1.0.distance(to: $1.1) }
        var u = chordLengthParameterize(points)
        for step in 0...8 {
            let curve = generate(points, u, startTangent, endTangent)
            let (deviation, _) = maxDeviation(points, curve, u)
            if deviation < limit {
                let handles = max(curve.c1.distance(to: first), curve.c2.distance(to: last))
                return handles <= longest ? curve : nil
            }
            guard step < 8, deviation < limit * 16 else { return nil }
            u = reparameterize(points, u, curve)
        }
        return nil
    }

    /// Smoothed path through `points`, closing it when the ends nearly meet.
    public static func smoothPath(for points: [Vec2], error: Double, attemptToClose: Bool) -> PathData? {
        var points = points
        var closed = false
        if attemptToClose, points.count > 3 {
            let first = points[0]
            let last = points[points.count - 1]
            if first.distance(to: last) < error * 2 {
                closed = true
                let mean = Vec2.midpoint(first, last)
                points[0] = mean
                points[points.count - 1] = mean
            }
        }
        let fitted = segments(for: points, error: error)
        guard !fitted.isEmpty else { return nil }
        var path = PathData(segments: fitted, closed: closed)
        guard path.nodes.count > 1 else { return nil }

        if closed {
            // Make the handles at the seam collinear while keeping their lengths.
            var node = path.nodes[0]
            let outDelta = node.outPoint - node.anchor
            let inDelta = node.inPoint - node.anchor
            let newIn = ((inDelta - outDelta) / 2).normalized * inDelta.length
            let newOut = ((outDelta - inDelta) / 2).normalized * outDelta.length
            node.inPoint = node.anchor + newIn
            node.outPoint = node.anchor + newOut
            path.nodes[0] = node
        }
        return path
    }

    private static func fit(_ d: ArraySlice<Vec2>, _ tHat1: Vec2, _ tHat2: Vec2, _ error: Double,
                            _ result: inout [BezierSegment], depth: Int) {
        let points = Array(d)
        let count = points.count

        if count == 2 {
            let dist = points[0].distance(to: points[1]) / 3
            result.append(BezierSegment(p0: points[0], c1: points[0] + tHat1 * dist, c2: points[1] + tHat2 * dist, p1: points[1]))
            return
        }

        var u = chordLengthParameterize(points)
        var curve = generate(points, u, tHat1, tHat2)
        var (maxError, split) = maxDeviation(points, curve, u)
        if maxError < error * error {
            result.append(curve)
            return
        }

        if maxError < error * error * 16 {
            for _ in 0..<8 {
                u = reparameterize(points, u, curve)
                curve = generate(points, u, tHat1, tHat2)
                (maxError, split) = maxDeviation(points, curve, u)
                if maxError < error * error {
                    result.append(curve)
                    return
                }
            }
        }

        if depth > 32 {
            result.append(curve)
            return
        }

        var center = (points[split - 1] - points[split + 1]).normalized
        if center == .zero {
            let v = points[split] - points[split - 1]
            center = Vec2(-v.y, v.x).normalized
        }
        fit(points[0...split], tHat1, center, error, &result, depth: depth + 1)
        fit(points[split..<count], -center, tHat2, error, &result, depth: depth + 1)
    }

    private static func generate(_ d: [Vec2], _ u: [Double], _ tHat1: Vec2, _ tHat2: Vec2) -> BezierSegment {
        let first = d[0]
        let last = d[d.count - 1]
        var c00 = 0.0, c01 = 0.0, c11 = 0.0, x0 = 0.0, x1 = 0.0

        for i in d.indices {
            let t = u[i]
            let s = 1 - t
            let b0 = s * s * s, b1 = 3 * t * s * s, b2 = 3 * t * t * s, b3 = t * t * t
            let a1 = tHat1 * b1
            let a2 = tHat2 * b2
            c00 += a1.dot(a1)
            c01 += a1.dot(a2)
            c11 += a2.dot(a2)
            let tmp = d[i] - (first * (b0 + b1) + last * (b2 + b3))
            x0 += a1.dot(tmp)
            x1 += a2.dot(tmp)
        }

        let detC = c00 * c11 - c01 * c01
        var alphaL = 0.0
        var alphaR = 0.0
        if abs(detC) > 1e-12 {
            alphaL = (x0 * c11 - x1 * c01) / detC
            alphaR = (c00 * x1 - c01 * x0) / detC
        }

        let segmentLength = first.distance(to: last)
        let epsilon = 1e-6 * segmentLength
        if alphaL < epsilon || alphaR < epsilon {
            alphaL = segmentLength / 3
            alphaR = segmentLength / 3
        }
        return BezierSegment(p0: first, c1: first + tHat1 * alphaL, c2: last + tHat2 * alphaR, p1: last)
    }

    private static func chordLengthParameterize(_ d: [Vec2]) -> [Double] {
        var u = [Double](repeating: 0, count: d.count)
        for i in 1..<d.count { u[i] = u[i - 1] + d[i - 1].distance(to: d[i]) }
        let total = u[d.count - 1]
        return total > 0 ? u.map { $0 / total } : u
    }

    /// One Newton-Raphson step per parameter.
    private static func reparameterize(_ d: [Vec2], _ u: [Double], _ curve: BezierSegment) -> [Double] {
        zip(d, u).map { point, t in
            let diff = curve.point(at: t) - point
            let d1 = curve.derivative(at: t)
            let d2 = curve.secondDerivative(at: t)
            let denominator = d1.dot(d1) + diff.dot(d2)
            guard abs(denominator) > 1e-12 else { return t }
            return min(1, max(0, t - diff.dot(d1) / denominator))
        }
    }

    private static func maxDeviation(_ d: [Vec2], _ curve: BezierSegment, _ u: [Double]) -> (Double, Int) {
        var worst = 0.0
        var split = d.count / 2
        for i in 1..<(d.count - 1) {
            let distance = (curve.point(at: u[i]) - d[i]).lengthSquared
            if distance >= worst {
                worst = distance
                split = i
            }
        }
        return (worst, split)
    }
}
