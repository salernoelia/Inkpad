import Foundation

/// Finds the area lines enclose around a point, however many of them it takes
/// to close it off: two crossing spirals make a cell out of four arcs.
public struct RegionFinder: Sendable {
    public struct Line: Sendable {
        public var contour: PathData
        /// An end of an open line that stops this close to another still closes it.
        public var gap: Double

        public init(_ contour: PathData, gap: Double = 0) {
            self.contour = contour
            self.gap = gap
        }
    }

    public struct Region: Sendable {
        public var outer: PathData
        /// Outlines standing free inside the area.
        public var holes: [PathData]
        /// The lines along the outer edge.
        public var lines: Set<Int>

        public func contains(_ point: Vec2) -> Bool {
            outer.contains(point) && !holes.contains { $0.contains(point) }
        }
    }

    /// A straight stretch of a flattened segment, or of a bridge over a gap.
    private struct Chord {
        var a, b: Vec2
        var line, segment: Int
        var t0, t1: Double
    }

    private struct Edge {
        var from, to: Int
        var chord: Int
        /// How far along the chord each end is.
        var u0, u1: Double
    }

    /// A closed walk along edges. `forward` says which way each is taken.
    private struct Loop {
        var steps: [(edge: Int, forward: Bool)]
        var points: [Vec2]
        var area: Double
        var component: Int
    }

    private let lines: [Line]
    private var chords: [Chord] = []
    private var nodes: [Vec2] = []
    private var edges: [Edge] = []
    private var loops: [Loop] = []

    /// How close two points must be to count as one.
    private static let weld = 0.001

    public init(lines: [Line], flatness: Double = 0.05) {
        self.lines = lines
        flatten(max(flatness, 0.001))
        bridge()
        connect(split())
        trace()
    }

    public func region(at point: Vec2) -> Region? {
        // Loops wound this way bound an area; the other way round is the
        // outside of a connected bunch of lines.
        let around = loops.filter { $0.area > 0 && Self.encloses($0.points, point) }
        guard let outer = around.min(by: { $0.area < $1.area }) else { return nil }
        let inside = loops.filter {
            $0.area < 0 && $0.component != outer.component && -$0.area < outer.area
                && Self.encloses(outer.points, $0.points[0])
        }
        let holes = inside.filter { hole in
            !inside.contains { $0.component != hole.component && Self.encloses($0.points, hole.points[0]) }
        }
        let used = outer.steps.map { chords[edges[$0.edge].chord].line }.filter { $0 >= 0 }
        return Region(outer: path(outer), holes: holes.map(path), lines: Set(used))
    }

    // MARK: Building

    private mutating func flatten(_ tolerance: Double) {
        for (i, line) in lines.enumerated() where line.contour.isFinite {
            for j in 0..<line.contour.segmentCount {
                let s = line.contour.segment(j)
                var count = 1
                if !s.isStraight {
                    // Wang's bound on how many even steps keep within tolerance.
                    let bend = max((s.p0 - s.c1 * 2 + s.c2).length, (s.c1 - s.c2 * 2 + s.p1).length)
                    count = max(1, min(128, Int((0.75 * bend / tolerance).squareRoot().rounded(.up))))
                }
                var previous = s.p0
                for k in 1...count {
                    let t = Double(k) / Double(count)
                    let next = k == count ? s.p1 : s.point(at: t)
                    if next.distance(to: previous) > Self.weld {
                        chords.append(Chord(a: previous, b: next, line: i, segment: j,
                                            t0: Double(k - 1) / Double(count), t1: t))
                        previous = next
                    }
                }
            }
        }
    }

    /// Joins loose ends to whatever they nearly touch.
    private mutating func bridge() {
        var bridges: [Chord] = []
        for (i, line) in lines.enumerated() where !line.contour.closed && line.gap > 0 {
            guard let first = line.contour.nodes.first?.anchor, let last = line.contour.nodes.last?.anchor else { continue }
            let own = chords.indices.filter { chords[$0].line == i }
            for (end, order) in [(first, own), (last, own.reversed())] {
                // The stretch next to the end is near it without being a gap.
                var travelled = 0.0
                var skipped: Set<Int> = []
                for c in order {
                    guard travelled <= line.gap * 2 else { break }
                    skipped.insert(c)
                    travelled += chords[c].a.distance(to: chords[c].b)
                }
                var best: (distance: Double, point: Vec2)?
                for (c, chord) in chords.enumerated() where !skipped.contains(c) {
                    let point = Self.closest(end, chord.a, chord.b)
                    let distance = end.distance(to: point)
                    if distance <= line.gap, distance < best?.distance ?? .infinity { best = (distance, point) }
                }
                guard let best, best.distance > Self.weld else { continue }
                // A little past, so the two cross rather than barely meet.
                let over = best.point + (best.point - end).normalized * (Self.weld * 4)
                bridges.append(Chord(a: end, b: over, line: -1, segment: 0, t0: 0, t1: 1))
            }
        }
        chords += bridges
    }

    /// Where each chord has to be cut, found by sweeping from left to right.
    private func split() -> [[Double]] {
        var cuts = Array(repeating: [0.0, 1.0], count: chords.count)
        let boxes = chords.map { Rect($0.a, $0.b).expanded(by: Self.weld) }
        var active: [Int] = []
        for i in chords.indices.sorted(by: { boxes[$0].minX < boxes[$1].minX }) {
            active.removeAll { boxes[$0].maxX < boxes[i].minX }
            for j in active where boxes[i].minY <= boxes[j].maxY && boxes[j].minY <= boxes[i].maxY {
                let p = chords[i], q = chords[j]
                let r = p.b - p.a, s = q.b - q.a
                let turn = r.cross(s)
                if abs(turn) > 1e-9 * r.length * s.length {
                    let u = (q.a - p.a).cross(s) / turn
                    let v = (q.a - p.a).cross(r) / turn
                    let slackU = Self.weld / r.length, slackV = Self.weld / s.length
                    if u >= -slackU, u <= 1 + slackU, v >= -slackV, v <= 1 + slackV {
                        cuts[i].append(min(1, max(0, u)))
                        cuts[j].append(min(1, max(0, v)))
                    }
                } else if abs((q.a - p.a).cross(r)) / r.length < Self.weld {
                    // Lying along each other: cut each where the other ends.
                    for point in [q.a, q.b] {
                        let u = (point - p.a).dot(r) / r.lengthSquared
                        if u > 0, u < 1 { cuts[i].append(u) }
                    }
                    for point in [p.a, p.b] {
                        let v = (point - q.a).dot(s) / s.lengthSquared
                        if v > 0, v < 1 { cuts[j].append(v) }
                    }
                }
            }
            active.append(i)
        }
        return cuts
    }

    private mutating func connect(_ cuts: [[Double]]) {
        var cells: [SIMD2<Int>: [Int]] = [:]
        func node(_ point: Vec2) -> Int {
            let cell = SIMD2(Int((point.x / Self.weld / 2).rounded(.down)), Int((point.y / Self.weld / 2).rounded(.down)))
            for dx in -1...1 {
                for dy in -1...1 {
                    for id in cells[cell &+ SIMD2(dx, dy)] ?? [] where nodes[id].distance(to: point) <= Self.weld * 2 {
                        return id
                    }
                }
            }
            nodes.append(point)
            cells[cell, default: []].append(nodes.count - 1)
            return nodes.count - 1
        }
        var seen: Set<SIMD2<Int>> = []
        for (i, chord) in chords.enumerated() {
            let sorted = cuts[i].sorted()
            var last = (u: sorted[0], node: node(chord.a + (chord.b - chord.a) * sorted[0]))
            for u in sorted.dropFirst() {
                let next = node(chord.a + (chord.b - chord.a) * u)
                guard next != last.node else { continue }
                if seen.insert(SIMD2(min(last.node, next), max(last.node, next))).inserted {
                    edges.append(Edge(from: last.node, to: next, chord: i, u0: last.u, u1: u))
                }
                last = (u, next)
            }
        }
    }

    /// Edges with an area on only one side, or none, cannot bound anything.
    private func dangling(_ around: [[(edge: Int, node: Int)]]) -> [Bool] {
        var result = Array(repeating: false, count: edges.count)
        var found = Array(repeating: -1, count: nodes.count)
        var low = found
        var clock = 0
        for root in nodes.indices where found[root] < 0 {
            var stack: [(node: Int, from: Int, next: Int)] = [(root, -1, 0)]
            found[root] = clock
            low[root] = clock
            clock += 1
            while let top = stack.last {
                if top.next < around[top.node].count {
                    stack[stack.count - 1].next += 1
                    let step = around[top.node][top.next]
                    guard step.edge != top.from else { continue }
                    if found[step.node] < 0 {
                        found[step.node] = clock
                        low[step.node] = clock
                        clock += 1
                        stack.append((step.node, step.edge, 0))
                    } else {
                        low[top.node] = min(low[top.node], found[step.node])
                    }
                } else {
                    stack.removeLast()
                    guard let parent = stack.last else { continue }
                    low[parent.node] = min(low[parent.node], low[top.node])
                    if low[top.node] > found[parent.node] { result[top.from] = true }
                }
            }
        }
        return result
    }

    private mutating func trace() {
        var around: [[(edge: Int, node: Int)]] = Array(repeating: [], count: nodes.count)
        for (i, edge) in edges.enumerated() {
            around[edge.from].append((i, edge.to))
            around[edge.to].append((i, edge.from))
        }
        let drop = dangling(around)
        for n in around.indices {
            around[n] = around[n].filter { !drop[$0.edge] }
                .sorted { (nodes[$0.node] - nodes[n]).angle < (nodes[$1.node] - nodes[n]).angle }
        }

        var component = Array(repeating: -1, count: nodes.count)
        for root in nodes.indices where component[root] < 0 {
            var pending = [root]
            component[root] = root
            while let n = pending.popLast() {
                for step in around[n] where component[step.node] < 0 {
                    component[step.node] = root
                    pending.append(step.node)
                }
            }
        }

        var taken = Set<Int>()
        for (start, edge) in edges.enumerated() where !drop[start] {
            for forward in [true, false] where !taken.contains(start * 2 + (forward ? 0 : 1)) {
                var steps: [(edge: Int, forward: Bool)] = []
                var points: [Vec2] = []
                var here = (edge: start, forward: forward)
                while taken.insert(here.edge * 2 + (here.forward ? 0 : 1)).inserted {
                    steps.append(here)
                    let e = edges[here.edge]
                    let from = here.forward ? e.from : e.to, to = here.forward ? e.to : e.from
                    points.append(nodes[from])
                    // Leave by the neighbor just before the way we came, which
                    // keeps one area on the same side all the way round.
                    guard let back = around[to].firstIndex(where: { $0.edge == here.edge }) else { break }
                    let next = around[to][(back + around[to].count - 1) % around[to].count]
                    here = (next.edge, edges[next.edge].from == to)
                }
                guard points.count > 1 else { continue }
                var area = 0.0
                for i in points.indices {
                    area += points[i].cross(points[(i + 1) % points.count])
                }
                loops.append(Loop(steps: steps, points: points, area: area / 2, component: component[edge.from]))
            }
        }
        loops.removeAll { abs($0.area) < 0.01 }
    }

    // MARK: Results

    /// The loop as curves again, cut from the segments it runs along.
    private func path(_ loop: Loop) -> PathData {
        struct Run {
            var line, segment: Int
            var t0, t1: Double
            var from, to: Vec2
        }
        var runs: [Run] = []
        for step in loop.steps {
            let e = edges[step.edge]
            let chord = chords[e.chord]
            let a = chord.t0 + (chord.t1 - chord.t0) * e.u0
            let b = chord.t0 + (chord.t1 - chord.t0) * e.u1
            let run = Run(line: chord.line, segment: chord.segment,
                          t0: step.forward ? a : b, t1: step.forward ? b : a,
                          from: nodes[step.forward ? e.from : e.to], to: nodes[step.forward ? e.to : e.from])
            if let last = runs.last, last.line == run.line, run.line >= 0, last.segment == run.segment,
               abs(last.t1 - run.t0) < 1e-6, (last.t1 - last.t0) * (run.t1 - run.t0) > 0 {
                runs[runs.count - 1].t1 = run.t1
                runs[runs.count - 1].to = run.to
            } else {
                runs.append(run)
            }
        }
        let segments = runs.map { run -> BezierSegment in
            var curve = BezierSegment(line: run.from, run.to)
            guard run.line >= 0 else { return curve }
            let whole = lines[run.line].contour.segment(run.segment)
            let low = min(run.t0, run.t1), high = max(run.t0, run.t1)
            guard !whole.isStraight, high - low > 1e-9 else { return curve }
            var part = high < 1 ? whole.split(at: high).0 : whole
            if low > 0 { part = part.split(at: low / high).1 }
            if run.t0 > run.t1 { part = part.reversed() }
            // Ends go exactly on the junctions, the handles with them.
            curve = BezierSegment(p0: run.from, c1: part.c1 + (run.from - part.p0),
                                  c2: part.c2 + (run.to - part.p1), p1: run.to)
            return curve
        }
        return PathData(segments: segments, closed: true)
    }

    private static func closest(_ p: Vec2, _ a: Vec2, _ b: Vec2) -> Vec2 {
        let line = b - a
        guard line.lengthSquared > 0 else { return a }
        return a + line * max(0, min(1, (p - a).dot(line) / line.lengthSquared))
    }

    private static func encloses(_ polygon: [Vec2], _ p: Vec2) -> Bool {
        var inside = false
        var j = polygon.count - 1
        for i in polygon.indices {
            let a = polygon[i], b = polygon[j]
            if (a.y > p.y) != (b.y > p.y), p.x < a.x + (p.y - a.y) / (b.y - a.y) * (b.x - a.x) { inside.toggle() }
            j = i
        }
        return inside
    }
}
