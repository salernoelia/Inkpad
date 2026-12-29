import Foundation

/// Redraws an outline with fewer nodes while staying within `tolerance` of it.
///
/// The outline is cut at its corners, and every stretch between two corners is covered by as few
/// curves as possible. A stretch that would not get simpler is left exactly as it was.
public struct PathSimplifier: Hashable, Sendable {
    /// How far the new outline may stray from the old one, in document units.
    public var tolerance: Double
    /// Whether sharp turns stay where they are instead of being rounded off.
    public var keepsCorners: Bool

    public init(tolerance: Double, keepsCorners: Bool = true) {
        self.tolerance = tolerance
        self.keepsCorners = keepsCorners
    }

    /// Turns sharper than this count as corners.
    private static let cornerCosine = cos(30 * Double.pi / 180)

    public func simplified(_ path: PathData) -> PathData {
        guard path.nodes.count > 2, path.isFinite, tolerance > 0, let box = path.controlBounds else { return path }
        // A small contour of a large shape must not vanish within the shape's tolerance.
        let diagonal = Vec2(box.width, box.height).length
        let worker = Worker(path: path, tolerance: min(tolerance, diagonal * 0.05), keepsCorners: keepsCorners)
        let result = worker.run()
        return result.isFinite && result.nodes.count < path.nodes.count ? result : path
    }

    /// Simplifies only the part of the outline between the picked nodes.
    public func simplified(_ path: PathData, between picked: Set<Int>) -> PathData {
        let count = path.nodes.count
        guard let range = Self.stretch(of: path, between: picked) else { return path }
        guard range.count < count else { return simplified(path) }
        let first = range.lowerBound
        let last = range.upperBound
        let stretch = PathData(nodes: (first...last).map { path.nodes[$0 % count] })
        var simple = simplified(stretch).nodes
        simple[0].inPoint = stretch.nodes[0].inPoint
        simple[simple.count - 1].outPoint = stretch.nodes[stretch.nodes.count - 1].outPoint
        if path.closed {
            let rest = last + 1 < first + count ? ((last + 1)..<(first + count)).map { path.nodes[$0 % count] } : []
            return PathData(nodes: simple + rest, closed: true)
        }
        return PathData(nodes: Array(path.nodes[..<first]) + simple + Array(path.nodes[(last + 1)...]))
    }

    /// The nodes from the first to the last picked one, or nil when there are none in between. On a
    /// closed contour the widest gap without picked nodes is left out, and the range may run past
    /// the last node and on from the first.
    public static func stretch(of path: PathData, between picked: Set<Int>) -> ClosedRange<Int>? {
        let count = path.nodes.count
        let picked = picked.filter { path.nodes.indices.contains($0) }.sorted()
        guard var first = picked.first, var last = picked.last, last > first else { return nil }
        if path.closed {
            var widest = first + count - last
            for (a, b) in zip(picked, picked.dropFirst()) where b - a > widest {
                widest = b - a
                first = b
                last = a + count
            }
        }
        return last - first > 1 ? first...last : nil
    }

    private static func turns(_ a: Vec2, _ b: Vec2) -> Bool {
        a != .zero && b != .zero && a.normalized.dot(b.normalized) < cornerCosine
    }

    // MARK: One contour

    private struct Worker {
        let path: PathData
        let tolerance: Double
        let keepsCorners: Bool
        let segments: [BezierSegment]
        let lengths: [Double]

        init(path: PathData, tolerance: Double, keepsCorners: Bool) {
            self.path = path
            self.tolerance = tolerance
            self.keepsCorners = keepsCorners
            // Doubled nodes have no direction of their own.
            segments = path.segments.filter { !($0.p0 == $0.p1 && $0.c1 == $0.p0 && $0.c2 == $0.p1) }
            lengths = segments.map(\.length)
            window = min(tolerance * 4, lengths.reduce(0, +) / 40)
        }

        /// How far around a node its direction is judged, so that jitter does not count as a turn.
        /// A large tolerance must not look so far that it sees past the next bend.
        let window: Double

        func run() -> PathData {
            guard segments.count > 1 else { return path }
            let breaks = keepsCorners ? self.breaks() : []
            var pieces: [BezierSegment] = []
            if !path.closed {
                let ends = [0] + breaks + [segments.count]
                for (a, b) in zip(ends, ends.dropFirst()) { pieces += fitted(Array(a..<b), seam: nil) }
            } else if let start = breaks.first {
                let ends = breaks + [start + segments.count]
                for (a, b) in zip(ends, ends.dropFirst()) {
                    pieces += fitted((a..<b).map { $0 % segments.count }, seam: nil)
                }
            } else {
                let start = sharpestNode()
                let around = (0..<segments.count).map { (start + $0) % segments.count }
                pieces = fitted(around, seam: direction(from: start, forward: true) - direction(from: start, forward: false))
            }
            if path.closed {
                if pieces.count == 1 {
                    let halves = pieces[0].split(at: 0.5)
                    pieces = [halves.0, halves.1]
                }
                // Two lines there and back enclose nothing.
                guard pieces.count > 2 || pieces.contains(where: { !$0.isLine }) else { return path }
            }
            return PathData(segments: pieces, closed: path.closed)
        }

        /// The nodes, named by the segment that leaves them, where one stretch ends and the next begins.
        private func breaks() -> [Int] {
            let count = segments.count
            var sharpness = [Double](repeating: 1, count: count)
            var result = Set<Int>()
            for i in (path.closed ? 0 : 1)..<count {
                let before = segments[(i + count - 1) % count]
                let after = segments[i]
                if turns(before.tangent(at: 1), after.tangent(at: 0)) {
                    let arriving = -direction(from: i, forward: false)
                    let leaving = direction(from: i, forward: true)
                    if turns(arriving, leaving) { sharpness[i] = arriving.normalized.dot(leaving.normalized) }
                }
                if before.isStraight != after.isStraight {
                    // A long line keeps its ends, so a rounded rectangle keeps its sides.
                    let line = before.isStraight ? lengths[(i + count - 1) % count] : lengths[i]
                    if line >= tolerance * 10 { result.insert(i) }
                }
            }
            for i in 0..<count where sharpness[i] < 1 && isSharpest(i, sharpness) { result.insert(i) }
            return result.sorted()
        }

        /// Jitter around a corner can make several nodes look sharp; only the sharpest one is the corner.
        private func isSharpest(_ index: Int, _ sharpness: [Double]) -> Bool {
            let count = segments.count
            var distance = 0.0
            var i = index
            for _ in 1..<count {
                guard path.closed || i + 1 < count else { break }
                distance += lengths[i]
                i = (i + 1) % count
                guard distance < window else { break }
                if sharpness[i] < sharpness[index] { return false }
            }
            distance = 0
            i = index
            for _ in 1..<count {
                guard path.closed || i > 0 else { break }
                i = (i + count - 1) % count
                distance += lengths[i]
                guard distance < window else { break }
                if sharpness[i] <= sharpness[index] { return false }
            }
            return true
        }

        /// The way the outline leaves a node, looking one window ahead or back.
        private func direction(from node: Int, forward: Bool) -> Vec2 {
            let count = segments.count
            let reach = path.closed ? count : (forward ? count - node : node)
            let run = (0..<reach).lazy.map { (step: Int) -> BezierSegment in
                if forward { return segments[(node + step) % count] }
                return segments[(node - 1 - step + count) % count].reversed()
            }
            return direction(along: run)
        }

        /// The direction in which a run of segments sets out. A curve says so itself; short lines are
        /// likely jitter, so they are judged by where they lead to.
        private func direction(along run: some Sequence<BezierSegment>) -> Vec2 {
            var left = window
            var origin: Vec2?
            var end = Vec2.zero
            for segment in run {
                let length = segment.length
                if origin == nil, !segment.isStraight || length >= left { return segment.tangent(at: 0).normalized }
                let start = origin ?? segment.p0
                if length >= left {
                    return (segment.point(at: segment.parameter(atDistance: left)) - start).normalized
                }
                origin = start
                end = segment.p1
                left -= length
            }
            return origin.map { (end - $0).normalized } ?? .zero
        }

        /// Where a smooth closed contour bends most, which is where a node is least noticed.
        private func sharpestNode() -> Int {
            func bend(_ i: Int) -> Double { direction(from: i, forward: true).dot(direction(from: i, forward: false)) }
            let bends = segments.indices.map(bend)
            // Nearly equal bends must not be told apart by rounding.
            let top = bends.max() ?? 0
            return bends.firstIndex { $0 > top - 1e-6 } ?? 0
        }

        // MARK: One stretch

        /// Covers a run of segments with fewer curves. `seam` is the direction through both ends of a
        /// contour without corners.
        private func fitted(_ run: [Int], seam: Vec2?) -> [BezierSegment] {
            let original = run.map { segments[$0] }
            guard original.count > 1 else { return original }
            let line = Line(original, tolerance: tolerance, window: window)
            if seam == nil, line.isStraight(within: tolerance) {
                return [BezierSegment(line: line.points[0], line.points[line.points.count - 1])]
            }
            let start: Vec2
            let end: Vec2
            if let seam {
                start = seam.normalized
                end = -start
            } else {
                start = direction(along: original)
                end = direction(along: original.reversed().lazy.map { $0.reversed() })
            }
            let error = tolerance * 0.75
            guard var best = line.cover(error: error, start: start, end: end, limit: original.count - 1) else { return original }
            // The first cover stretches every curve to its limit and leaves a scrap at the end. The
            // smallest error that needs no more curves spreads them evenly instead.
            if best.count > 1, best.count <= 40 {
                var low = 0.0
                var high = error
                for _ in 0..<6 {
                    let middle = (low + high) / 2
                    if let even = line.cover(error: middle, start: start, end: end, limit: best.count) {
                        best = even
                        high = middle
                    } else {
                        low = middle
                    }
                }
            }
            return best
        }

        private func turns(_ a: Vec2, _ b: Vec2) -> Bool { PathSimplifier.turns(a, b) }
    }

    // MARK: Points along a stretch

    /// A stretch as closely spaced points with their distance from its start.
    private struct Line {
        var points: [Vec2] = []
        var distances: [Double] = []
        let window: Double

        init(_ segments: [BezierSegment], tolerance: Double, window: Double) {
            var corners = [segments[0].p0]
            for segment in segments { segment.flatten(tolerance: tolerance / 4, into: &corners) }
            let length = zip(corners, corners.dropFirst()).reduce(0) { $0 + $1.0.distance(to: $1.1) }
            // A curve is only checked at the points, so no gap may be wide enough to hide a bulge.
            let gap = max(tolerance * 2, length / 500)
            var travelled = 0.0
            points.append(corners[0])
            distances.append(0)
            for (a, b) in zip(corners, corners.dropFirst()) {
                let reach = a.distance(to: b)
                guard reach > 1e-9 else { continue }
                let steps = max(1, Int((reach / gap).rounded(.up)))
                for step in 1...steps {
                    let t = Double(step) / Double(steps)
                    points.append(step == steps ? b : a.lerp(to: b, t))
                    distances.append(travelled + reach * t)
                }
                travelled += reach
            }
            self.window = max(window, length / 200)
        }

        func isStraight(within tolerance: Double) -> Bool {
            guard points.count > 2 else { return true }
            let origin = points[0]
            let chord = points[points.count - 1] - origin
            let length = chord.length
            guard length > tolerance else { return false }
            let along = chord / length
            var furthest = 0.0
            for point in points {
                let offset = point - origin
                let reach = offset.dot(along)
                guard abs(offset.cross(along)) <= tolerance, reach >= furthest - tolerance, reach <= length + tolerance else {
                    return false
                }
                furthest = max(furthest, reach)
            }
            return true
        }

        /// As few curves as possible, each as long as it can be, or nil when more than `limit` are needed.
        func cover(error: Double, start: Vec2, end: Vec2, limit: Int) -> [BezierSegment]? {
            let last = points.count - 1
            guard last > 0, limit > 0, error > 0 else { return nil }
            var result: [BezierSegment] = []
            var from = 0
            var reach = last
            while from < last {
                guard result.count < limit else { return nil }
                let leaving = from == 0 ? start : tangent(at: from)
                func curve(to index: Int) -> BezierSegment? {
                    let arriving = index == last ? end : -tangent(at: index)
                    return CurveFit.segment(for: points[from...index], error: error, startTangent: leaving, endTangent: arriving)
                }
                if let whole = curve(to: last) {
                    result.append(whole)
                    break
                }
                // The previous curve's reach is a good first guess; double it until it fails.
                var good = from + 1
                var bad = last
                var best = curve(to: good)
                var step = max(1, min(reach, last - from) / 2)
                while from + step < bad {
                    guard let longer = curve(to: from + step) else {
                        bad = from + step
                        break
                    }
                    good = max(good, from + step)
                    best = longer
                    step *= 2
                }
                while bad - good > 1 {
                    let middle = (good + bad) / 2
                    if let longer = curve(to: middle) {
                        good = middle
                        best = longer
                    } else {
                        bad = middle
                    }
                }
                guard let best else { return nil }
                result.append(best)
                reach = good - from
                from = good
            }
            return result
        }

        /// The direction at a point, taken evenly from both sides so that it follows the curve.
        private func tangent(at index: Int) -> Vec2 {
            let here = distances[index]
            let reach = min(window, here, distances[distances.count - 1] - here)
            let direction = (point(at: here + reach) - point(at: here - reach)).normalized
            return direction == .zero ? (points[index] - points[index - 1]).normalized : direction
        }

        private func point(at distance: Double) -> Vec2 {
            var low = 0
            var high = distances.count - 1
            while high - low > 1 {
                let middle = (low + high) / 2
                if distances[middle] <= distance { low = middle } else { high = middle }
            }
            let gap = distances[high] - distances[low]
            guard gap > 0 else { return points[low] }
            return points[low].lerp(to: points[high], min(1, max(0, (distance - distances[low]) / gap)))
        }
    }
}
