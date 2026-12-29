import Foundation

/// The area covered by a stroke whose width changes along the way.
///
/// It is made of pieces that all run the same way round, so that filling them together with the
/// non-zero rule leaves no gaps where they overlap. Gentle stretches become one smooth outline;
/// where the path turns more tightly than the stroke is wide, an offset curve would fold over
/// itself, and small wedges with round joins cover the area instead.
public struct VariableStroke: Sendable {
    public enum Cap: Sendable { case butt, round, square }

    /// The plain stroke's width, scaled by the profile.
    public var width: Double
    public var profile: WidthProfile
    public var cap: Cap
    /// How far the outline may be from the exact one.
    public var tolerance: Double

    public init(width: Double, profile: WidthProfile, cap: Cap = .round, tolerance: Double = 0.05) {
        self.width = width
        self.profile = profile
        self.cap = cap
        self.tolerance = tolerance
    }

    /// A place on the path with the reach of the stroke to either side.
    private struct Sample {
        var point: Vec2
        var tangent: Vec2
        var left: Double
        var right: Double
        /// Whether the offset outlines run forwards here instead of folding back.
        var gentle: Bool

        var normal: Vec2 { Vec2(-tangent.y, tangent.x) }
        var leftPoint: Vec2 { point + normal * left }
        var rightPoint: Vec2 { point - normal * right }
    }

    public func outline(of path: PathData) -> [PathData] {
        guard width > 0, path.isFinite else { return [] }
        let samples = samples(of: path)
        guard samples.count > 1, let first = samples.first, let last = samples.last else { return dot(path) }
        var pieces: [PathData] = []
        var start = 0
        for i in 1..<samples.count {
            let a = samples[i - 1], b = samples[i]
            // Two samples in one place are the two sides of a corner.
            if a.point == b.point {
                appendRibbon(samples[start..<i], to: &pieces)
                appendCorner(at: a, from: a.tangent, to: b.tangent, to: &pieces)
                start = i
            } else if !a.gentle || !b.gentle || a.tangent.dot(b.tangent) < 0.85 {
                appendRibbon(samples[start..<i], to: &pieces)
                appendWedge(a, b, to: &pieces)
                start = i
            }
        }
        appendRibbon(samples[start...], to: &pieces)
        if path.closed {
            // The widths of start and end may differ where they meet.
            var seam = last
            seam.left = max(first.left, last.left)
            seam.right = max(first.right, last.right)
            appendCorner(at: seam, from: last.tangent, to: first.tangent, to: &pieces)
        } else {
            appendCap(first, outwards: -first.tangent, to: &pieces)
            appendCap(last, outwards: last.tangent, to: &pieces)
        }
        return pieces
    }

    // MARK: Samples

    /// The point, direction and bend of the path at the shares of its length where they are needed.
    private func samples(of path: PathData) -> [Sample] {
        struct Place {
            var t: Double
            var distance: Double
        }
        let segments = path.segments.filter { $0.p0 != $0.p1 || $0.c1 != $0.p0 || $0.c2 != $0.p1 }.map {
            // Handles a third of the way along make a line run at an even pace.
            $0.isLine ? BezierSegment(p0: $0.p0, c1: $0.p0.lerp(to: $0.p1, 1 / 3), c2: $0.p0.lerp(to: $0.p1, 2 / 3), p1: $0.p1) : $0
        }
        var places: [[Place]] = []
        var total = 0.0
        let reach = width / 2 * profile.widest
        for segment in segments {
            var own = [Place(t: 0, distance: total)]
            let steps = steps(for: segment, reach: reach)
            var previous = segment.p0
            for step in 1...steps {
                let t = Double(step) / Double(steps)
                // A point halfway makes the chords follow the curve's length closely.
                let half = segment.point(at: (Double(step) - 0.5) / Double(steps))
                let point = segment.point(at: t)
                let chord = previous.distance(to: point)
                let bent = previous.distance(to: half) + half.distance(to: point)
                total += bent + (bent - chord) / 3
                own.append(Place(t: t, distance: total))
                previous = point
            }
            places.append(own)
        }
        guard total > 1e-9 else { return [] }

        // The widths between two stops follow a curve of their own.
        var wanted: [Double] = []
        for (a, b) in zip(profile.stops, profile.stops.dropFirst()) {
            wanted.append(b.position * total)
            guard a.left != b.left || a.right != b.right else { continue }
            let change = max(abs(a.left - b.left), abs(a.right - b.right)) * width / 2
            let parts = min(24, max(4, Int((change / max(tolerance, 1e-6)).squareRoot().rounded(.up))))
            for part in 1..<parts {
                wanted.append((a.position + (b.position - a.position) * Double(part) / Double(parts)) * total)
            }
        }
        wanted.sort()

        let widths = WidthProfile.Curve(profile)
        var result: [Sample] = []
        var next = 0
        for (segment, own) in zip(segments, places) {
            var ts = own
            var extra: [Place] = []
            for (a, b) in zip(own, own.dropFirst()) {
                while next < wanted.count, wanted[next] <= a.distance { next += 1 }
                while next < wanted.count, wanted[next] < b.distance {
                    let share = (wanted[next] - a.distance) / (b.distance - a.distance)
                    if share > 0.02, share < 0.98 {
                        extra.append(Place(t: a.t + (b.t - a.t) * share, distance: wanted[next]))
                    }
                    next += 1
                }
            }
            if !extra.isEmpty { ts = (own + extra).sorted { $0.t < $1.t } }
            for place in ts {
                let factors = widths.factors(at: place.distance / total)
                let tangent = segment.tangent(at: place.t).normalized
                guard tangent != .zero else { continue }
                let left = width / 2 * factors.left
                let right = width / 2 * factors.right
                let bend = segment.isStraight ? 0 : segment.curvature(at: place.t)
                let sample = Sample(point: segment.point(at: place.t), tangent: tangent, left: left, right: right,
                                    gentle: bend.isFinite && max(left, right) * abs(bend) < 0.8)
                if place.t == 0, let last = result.last, last.tangent.dot(tangent) > 0.99995 {
                    // The path runs on smoothly, so one sample stands for both segments.
                    result[result.count - 1].gentle = last.gentle && sample.gentle
                    continue
                }
                result.append(sample)
                if place.t == 0, result.count > 1 {
                    // Rounding must not open a gap between the two sides of a corner.
                    result[result.count - 1].point = result[result.count - 2].point
                }
            }
        }
        return result
    }

    /// Enough steps for the outline of the stroke, which is longer than the path on the outer side of a bend.
    private func steps(for segment: BezierSegment, reach: Double) -> Int {
        let bend = max((segment.p0 - segment.c1 * 2 + segment.c2).length, (segment.c1 - segment.c2 * 2 + segment.p1).length)
        guard bend > tolerance * 0.01 else { return 1 }
        let flat = (0.75 * bend / max(tolerance, 1e-6)).squareRoot()
        var turn = 0.0
        var previous = segment.tangent(at: 0).normalized
        for i in 1...16 {
            let tangent = segment.tangent(at: Double(i) / 16).normalized
            turn += acos(min(1, max(-1, previous.dot(tangent))))
            previous = tangent
        }
        let round = turn * (reach / max(tolerance, 1e-6) / 8).squareRoot()
        return min(96, max(4, Int(max(flat, round, turn / 0.2).rounded(.up))))
    }

    // MARK: Pieces

    /// One smooth outline around a gentle stretch.
    private func appendRibbon(_ samples: ArraySlice<Sample>, to pieces: inout [PathData]) {
        guard samples.count > 1 else { return }
        guard samples.contains(where: { $0.left + $0.right > 0 }) else { return }
        let there = side(samples.map(\.leftPoint))
        let back = side(samples.reversed().map(\.rightPoint))
        append(there + back, to: &pieces)
    }

    private func side(_ points: [Vec2]) -> [BezierSegment] {
        var cleaned: [Vec2] = []
        for point in points where cleaned.last.map({ $0.distance(to: point) > 1e-9 }) ?? true { cleaned.append(point) }
        guard cleaned.count > 2 else { return zip(cleaned, cleaned.dropFirst()).map { BezierSegment(line: $0, $1) } }
        let origin = cleaned[0], chord = cleaned[cleaned.count - 1] - origin
        let along = chord.normalized
        if along != .zero, cleaned.allSatisfy({ abs(($0 - origin).cross(along)) < tolerance * 0.05 }) {
            return [BezierSegment(line: origin, cleaned[cleaned.count - 1])]
        }
        return CurveFit.segments(for: cleaned, error: tolerance, startTangent: Self.tangent(cleaned[0], cleaned[1], cleaned[2]),
                                 endTangent: Self.tangent(cleaned[cleaned.count - 1], cleaned[cleaned.count - 2], cleaned[cleaned.count - 3]))
    }

    /// The direction at `a` of the parabola through three points.
    private static func tangent(_ a: Vec2, _ b: Vec2, _ c: Vec2) -> Vec2 {
        let h = a.distance(to: b), k = b.distance(to: c)
        let result = ((b - a) / h * (2 * h + k) - (c - b) / k * h).normalized
        return result == .zero ? (b - a).normalized : result
    }

    /// A short straight stretch between two samples, with round joins to the directions at its ends.
    private func appendWedge(_ a: Sample, _ b: Sample, to pieces: inout [PathData]) {
        let direction = (b.point - a.point).normalized
        guard direction != .zero else { return appendJoin(at: a, from: a.tangent, to: b.tangent, to: &pieces) }
        appendJoin(at: a, from: a.tangent, to: direction, to: &pieces)
        let normal = Vec2(-direction.y, direction.x)
        let corners = [a.point + normal * a.left, b.point + normal * b.left, b.point - normal * b.right, a.point - normal * a.right]
        append(zip(corners, corners.dropFirst()).map { BezierSegment(line: $0, $1) }, to: &pieces)
        appendJoin(at: b, from: direction, to: b.tangent, to: &pieces)
    }

    /// A corner of the path. Next to lines shorter than the stroke is wide, a full disc also covers
    /// what the lines leave open on the inner side.
    private func appendCorner(at sample: Sample, from: Vec2, to: Vec2, to pieces: inout [PathData]) {
        let radius = min(sample.left, sample.right)
        if radius > 0, from.dot(to) < 0.94 { append(Self.arc(center: sample.point, radius: radius, from: 0, sweep: 2 * .pi), to: &pieces) }
        if sample.left != sample.right || from.dot(to) >= 0.94 { appendJoin(at: sample, from: from, to: to, to: &pieces) }
    }

    /// Fills the outer side of a turn.
    private func appendJoin(at sample: Sample, from: Vec2, to: Vec2, to pieces: inout [PathData]) {
        let turn = atan2(from.cross(to), from.dot(to))
        guard abs(turn) > 1e-6 else { return }
        // Turning left opens a gap on the right.
        let radius = turn > 0 ? sample.right : sample.left
        guard radius > 0 else { return }
        let start = turn > 0 ? Vec2(from.y, -from.x) : Vec2(-from.y, from.x)
        let arc = Self.arc(center: sample.point, radius: radius, from: start.angle, sweep: turn)
        append([BezierSegment(line: sample.point, arc[0].p0)] + arc, to: &pieces)
    }

    private func appendCap(_ sample: Sample, outwards: Vec2, to pieces: inout [PathData]) {
        guard sample.left + sample.right > 0 else { return }
        let radius = (sample.left + sample.right) / 2
        let center = Vec2.midpoint(sample.leftPoint, sample.rightPoint)
        switch cap {
        case .butt:
            break
        case .round:
            append(Self.arc(center: center, radius: radius, from: outwards.angle - .pi / 2, sweep: .pi), to: &pieces)
        case .square:
            let side = Vec2(-outwards.y, outwards.x) * radius
            let corners = [center + side, center + side + outwards * radius, center - side + outwards * radius, center - side]
            append(zip(corners, corners.dropFirst()).map { BezierSegment(line: $0, $1) }, to: &pieces)
        }
    }

    /// A path without length is a dot, if its caps have any shape.
    private func dot(_ path: PathData) -> [PathData] {
        guard let point = path.nodes.first?.anchor, cap != .butt, path.nodes.count > 1 else { return [] }
        let radius = width / 2 * profile.widest
        guard radius > 0 else { return [] }
        let box = Rect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2)
        return [cap == .round ? .oval(in: box) : .rectangle(box)]
    }

    private static func arc(center: Vec2, radius: Double, from angle: Double, sweep: Double) -> [BezierSegment] {
        let count = max(1, Int((abs(sweep) / (.pi / 2) - 1e-9).rounded(.up)))
        let step = sweep / Double(count)
        let reach = 4 / 3 * tan(step / 4) * radius
        return (0..<count).map { i in
            let a = Vec2.polar(radius: 1, angle: angle + step * Double(i))
            let b = Vec2.polar(radius: 1, angle: angle + step * Double(i + 1))
            let p0 = center + a * radius, p1 = center + b * radius
            return BezierSegment(p0: p0, c1: p0 + Vec2(-a.y, a.x) * reach, c2: p1 - Vec2(-b.y, b.x) * reach, p1: p1)
        }
    }

    /// Closes a run of segments with straight lines and turns it the way every piece goes.
    private func append(_ segments: [BezierSegment], to pieces: inout [PathData]) {
        guard let first = segments.first, let last = segments.last else { return }
        var closed: [BezierSegment] = []
        for segment in segments {
            if let previous = closed.last, previous.p1 != segment.p0 { closed.append(BezierSegment(line: previous.p1, segment.p0)) }
            closed.append(segment)
        }
        if last.p1 != first.p0 { closed.append(BezierSegment(line: last.p1, first.p0)) }
        guard closed.count > 1 else { return }
        var area = 0.0
        for segment in closed {
            area += segment.p0.cross(segment.c1) + segment.c1.cross(segment.c2) + segment.c2.cross(segment.p1)
        }
        guard area != 0 else { return }
        let path = PathData(segments: closed, closed: true)
        pieces.append(area > 0 ? path.reversed() : path)
    }
}
