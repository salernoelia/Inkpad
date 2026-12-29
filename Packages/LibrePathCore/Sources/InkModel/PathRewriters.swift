import Foundation
import InkGeometry

/// An effect that replaces outlines instead of moving points.
protocol PathRewriter: Sendable {
    /// `first` is the running number of the first path, so that random effects
    /// differ from path to path and stay the same from one drawing to the next.
    func rewrite(_ paths: [PathData], in box: Rect, first: Int, rule: FillRule) -> [PathData]
}

/// Repeatable random numbers from -1 to 1.
private func noise(_ seed: UInt64, _ path: Int, _ node: Int, _ channel: Int) -> Double {
    var x = seed &+ UInt64(bitPattern: Int64(path)) &* 0x9E3779B97F4A7C15
        &+ UInt64(bitPattern: Int64(node)) &* 0xC2B2AE3D27D4EB4F
        &+ UInt64(bitPattern: Int64(channel)) &* 0x165667B19E3779F9
    x = (x ^ (x >> 30)) &* 0xBF58476D1CE4E5B9
    x = (x ^ (x >> 27)) &* 0x94D049BB133111EB
    x ^= x >> 31
    return Double(x >> 11) / Double(1 << 52) - 1
}

/// Most points one path may be cut into.
private let pointLimit = 20_000

extension BezierSegment {
    /// The same line with handles a third of the way along, or the curve as is.
    fileprivate var withHandles: BezierSegment {
        guard isLine else { return self }
        let third = (p1 - p0) / 3
        return BezierSegment(p0: p0, c1: p0 + third, c2: p1 - third, p1: p1)
    }

    /// Point and direction at fractions of the length, in ascending order.
    fileprivate func stations(_ fractions: [Double]) -> [(point: Vec2, tangent: Vec2)] {
        if isLine {
            let direction = (p1 - p0).normalized
            return fractions.map { (p0.lerp(to: p1, $0), direction) }
        }
        let steps = 48
        var lengths = [0.0]
        var previous = p0
        for i in 1...steps {
            let next = point(at: Double(i) / Double(steps))
            lengths.append(lengths[i - 1] + previous.distance(to: next))
            previous = next
        }
        var i = 1
        return fractions.map { fraction in
            let target = fraction * lengths[steps]
            while i < steps, lengths[i] < target { i += 1 }
            let span = lengths[i] - lengths[i - 1]
            let t = (Double(i - 1) + (span > 0 ? (target - lengths[i - 1]) / span : 0)) / Double(steps)
            return (point(at: t), tangent(at: t))
        }
    }

    fileprivate func part(from a: Double, to b: Double) -> BezierSegment {
        if isLine { return BezierSegment(line: p0.lerp(to: p1, a), p0.lerp(to: p1, b)) }
        let upper = b < 1 ? split(at: b).0 : self
        return a > 0 && b > 0 ? upper.split(at: a / b).1 : upper
    }
}

extension PathData {
    /// A path through `points`, curved when `smooth`.
    fileprivate init(through points: [Vec2], closed: Bool, smooth: Bool) {
        guard smooth, points.count > 2 else {
            self.init(points: points, closed: closed)
            return
        }
        let count = points.count
        self.init(nodes: points.indices.map { i in
            let point = points[i]
            guard closed || (i > 0 && i < count - 1) else { return BezierNode(point) }
            let before = points[(i + count - 1) % count]
            let after = points[(i + 1) % count]
            let direction = (after - before).normalized
            return BezierNode(inPoint: point - direction * (point.distance(to: before) / 3), anchor: point,
                              outPoint: point + direction * (point.distance(to: after) / 3))
        }, closed: closed)
    }
}

struct Roughen: PathRewriter {
    var size: Double
    var detail: Double
    var smooth: Bool
    var seed: UInt64

    func rewrite(_ paths: [PathData], in box: Rect, first: Int, rule: FillRule) -> [PathData] {
        paths.enumerated().map { index, path in
            guard path.segmentCount > 0 else { return path }
            let share = max(1, pointLimit / path.segmentCount)
            var points: [Vec2] = []
            for i in 0..<path.segmentCount {
                let segment = path.segment(i)
                let pieces = max(1, Int((min(Double(share), segment.length * detail / 100) - 1e-6).rounded(.up)))
                points += segment.stations((0..<pieces).map { Double($0) / Double(pieces) }).map(\.point)
            }
            if !path.closed, let last = path.nodes.last { points.append(last.anchor) }
            let moved = points.enumerated().map { i, p in
                p + Vec2(noise(seed, first + index, i, 0), noise(seed, first + index, i, 1)) * size
            }
            return PathData(through: moved, closed: path.closed, smooth: smooth)
        }
    }
}

struct Zigzag: PathRewriter {
    var amplitude: Double
    var ridges: Int
    var smooth: Bool

    func rewrite(_ paths: [PathData], in box: Rect, first: Int, rule: FillRule) -> [PathData] {
        paths.map { path in
            guard path.segmentCount > 0 else { return path }
            let count = max(1, min(ridges, pointLimit / path.segmentCount))
            let fractions = (0..<count).map { (Double($0) + 0.5) / Double(count) }
            var points: [Vec2] = []
            var side = 1.0
            for i in 0..<path.segmentCount {
                let segment = path.segment(i)
                points.append(segment.p0)
                for station in segment.stations(fractions) {
                    points.append(station.point + Vec2(station.tangent.y, -station.tangent.x) * (amplitude * side))
                    side = -side
                }
            }
            if !path.closed, let last = path.nodes.last { points.append(last.anchor) }
            return PathData(through: points, closed: path.closed, smooth: smooth)
        }
    }
}

/// Pulls anchors and the curves between them opposite ways.
struct PuckerBloat: PathRewriter {
    var amount: Double

    func rewrite(_ paths: [PathData], in box: Rect, first: Int, rule: FillRule) -> [PathData] {
        let center = box.center
        func scaled(_ p: Vec2, _ s: Double) -> Vec2 { center + (p - center) * s }
        return paths.map { path in
            guard path.segmentCount > 0 else { return path }
            let segments = path.segments.map { segment in
                let s = segment.withHandles
                return BezierSegment(p0: scaled(s.p0, 1 - amount), c1: scaled(s.c1, 1 + amount),
                                     c2: scaled(s.c2, 1 + amount), p1: scaled(s.p1, 1 - amount))
            }
            return PathData(segments: segments, closed: path.closed)
        }
    }
}

struct Tweak: PathRewriter {
    var amount: Vec2
    var seed: UInt64

    func rewrite(_ paths: [PathData], in box: Rect, first: Int, rule: FillRule) -> [PathData] {
        paths.enumerated().map { index, path in
            PathData(nodes: path.nodes.enumerated().map { i, node in
                node.transformed(.translation(noise(seed, first + index, i, 0) * amount.x,
                                              noise(seed, first + index, i, 1) * amount.y))
            }, closed: path.closed)
        }
    }
}

struct RoundCorners: PathRewriter {
    var radius: Double

    func rewrite(_ paths: [PathData], in box: Rect, first: Int, rule: FillRule) -> [PathData] { paths.map(round) }

    private func round(_ path: PathData) -> PathData {
        let segments = path.segments.filter { $0.length > 1e-9 }
        let count = segments.count
        guard count > 1 else { return path }
        let lengths = segments.map(\.length)
        /// How much of each segment goes at its start and end, as a length.
        var trims = Array(repeating: (start: 0.0, end: 0.0), count: count)
        var cut = Array(repeating: false, count: count)
        for i in 0..<count where path.closed || i > 0 {
            let before = (i + count - 1) % count
            let turn = Self.turn(segments[before].tangent(at: 1), segments[i].tangent(at: 0))
            // Smooth points stay, and so do paths that double back on themselves.
            guard turn > 0.03, turn < .pi - 0.01 else { continue }
            let trim = min(radius * tan(turn / 2), lengths[before] / 2, lengths[i] / 2)
            trims[before].end = trim
            trims[i].start = trim
            cut[i] = true
        }
        guard cut.contains(true) else { return path }

        var result: [BezierSegment] = []
        let parts = segments.indices.map { i -> BezierSegment in
            let s = segments[i]
            func parameter(_ distance: Double) -> Double {
                s.isLine ? distance / lengths[i] : s.parameter(atDistance: distance)
            }
            let from = trims[i].start > 0 ? parameter(trims[i].start) : 0
            let to = trims[i].end > 0 ? parameter(lengths[i] - trims[i].end) : 1
            return s.part(from: from, to: max(from, to))
        }
        for i in 0..<count {
            // What is left of a side that both corners use up is a point.
            if parts[i].p0.distance(to: parts[i].p1) > 1e-6 || trims[i].start == 0 || trims[i].end == 0 {
                result.append(parts[i])
            }
            let next = (i + 1) % count
            if next == 0, !path.closed { break }
            if cut[next] { result.append(Self.fillet(from: parts[i], to: parts[next], sides: segments[i], segments[next])) }
        }
        return PathData(segments: result, closed: path.closed)
    }

    private static func turn(_ a: Vec2, _ b: Vec2) -> Double { abs(atan2(a.cross(b), a.dot(b))) }

    /// A curve that leaves one side and meets the other along their own
    /// directions; a circular arc between straight sides.
    private static func fillet(from a: BezierSegment, to b: BezierSegment, sides: BezierSegment,
                               _ other: BezierSegment) -> BezierSegment {
        let out = sides.isLine ? (sides.p1 - sides.p0).normalized : a.tangent(at: 1)
        let into = other.isLine ? (other.p1 - other.p0).normalized : b.tangent(at: 0)
        let angle = min(turn(out, into), .pi - 0.01)
        let chord = a.p1.distance(to: b.p0)
        let handle = angle > 1e-6 ? chord * (4.0 / 3) * tan(angle / 4) / (2 * sin(angle / 2)) : chord / 3
        return BezierSegment(p0: a.p1, c1: a.p1 + out * handle, c2: b.p0 - into * handle, p1: b.p0)
    }
}

/// Grows or shrinks closed shapes by adding or cutting away a stroke.
struct Offset: PathRewriter {
    var distance: Double
    var join: LineJoin
    var engine: any PathBooleanEngine

    func rewrite(_ paths: [PathData], in box: Rect, first: Int, rule: FillRule) -> [PathData] {
        let closed = paths.filter { $0.closed && $0.nodes.count > 1 }
        guard !closed.isEmpty else { return paths }
        let line = LineStyle(width: abs(distance) * 2, cap: .butt, join: join)
        let border = engine.outlineStroke(closed, line)
        guard !border.isEmpty else { return paths }
        let result = engine.combine([(closed, rule), (border, .evenOdd)], distance > 0 ? .union : .subtract)
        // Shrinking past the middle leaves nothing, which is right; growing never does.
        if result.isEmpty, distance > 0 { return paths }
        return result + paths.filter { !$0.closed || $0.nodes.count < 2 }
    }
}
