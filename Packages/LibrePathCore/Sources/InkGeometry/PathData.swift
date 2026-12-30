import Foundation
import Synchronization

/// How overlapping contours are filled.
public enum FillRule: String, Hashable, Sendable, Codable, CaseIterable {
    case nonZero
    case evenOdd
}

/// Bounds worked out once and shared by the copies of an unchanged path. Render
/// threads ask at the same time, hence the lock.
private final class BoundsCache: Sendable {
    let bounds = Mutex<Rect?>(nil)
}

/// A single contour of Bézier nodes.
public struct PathData: Hashable, Sendable, Codable {
    public var nodes: [BezierNode] {
        didSet { forgetBounds() }
    }
    public var closed: Bool {
        didSet { forgetBounds() }
    }
    private var cache = BoundsCache()

    /// Leaves the cache out of documents.
    private enum CodingKeys: String, CodingKey {
        case nodes, closed
    }

    public init(nodes: [BezierNode] = [], closed: Bool = false) {
        self.nodes = nodes
        self.closed = closed
    }

    public static func == (lhs: PathData, rhs: PathData) -> Bool {
        lhs.closed == rhs.closed && lhs.nodes == rhs.nodes
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(nodes)
        hasher.combine(closed)
    }

    /// A box of its own is emptied in place, so that editing many nodes in a
    /// row does not allocate each time.
    private mutating func forgetBounds() {
        if isKnownUniquelyReferenced(&cache) {
            cache.bounds.withLock { $0 = nil }
        } else {
            cache = BoundsCache()
        }
    }

    public init(points: [Vec2], closed: Bool = false) {
        self.init(nodes: points.map { BezierNode($0) }, closed: closed)
    }

    /// Rebuilds a path from consecutive segments.
    public init(segments: [BezierSegment], closed: Bool) {
        var nodes: [BezierNode] = []
        for (i, s) in segments.enumerated() {
            if i == 0 {
                nodes.append(BezierNode(inPoint: closed ? segments[segments.count - 1].c2 : s.p0, anchor: s.p0, outPoint: s.c1))
            } else {
                nodes.append(BezierNode(inPoint: segments[i - 1].c2, anchor: s.p0, outPoint: s.c1))
            }
        }
        if !closed, let last = segments.last {
            nodes.append(BezierNode(inPoint: last.c2, anchor: last.p1, outPoint: last.p1))
        }
        self.init(nodes: nodes, closed: closed)
    }

    public var segmentCount: Int {
        guard nodes.count > 1 else { return 0 }
        return closed ? nodes.count : nodes.count - 1
    }

    /// Segment from node `index` to the following node.
    public func segment(_ index: Int) -> BezierSegment {
        let a = nodes[index]
        let b = nodes[(index + 1) % nodes.count]
        return BezierSegment(p0: a.anchor, c1: a.outPoint, c2: b.inPoint, p1: b.anchor)
    }

    public var segments: [BezierSegment] { (0..<segmentCount).map(segment) }

    public var isFinite: Bool {
        nodes.allSatisfy { $0.anchor.isFinite && $0.inPoint.isFinite && $0.outPoint.isFinite }
    }

    /// Tight bounds of the drawn outline.
    public var bounds: Rect? {
        guard let first = nodes.first else { return nil }
        if let known = cache.bounds.withLock({ $0 }) { return known }
        var box = Rect(origin: first.anchor, size: .zero)
        for i in 0..<segmentCount { box = box.union(segment(i).bounds) }
        cache.bounds.withLock { $0 = box }
        return box
    }

    /// Bounds including all handles.
    public var controlBounds: Rect? {
        guard let first = nodes.first else { return nil }
        var box = Rect(origin: first.inPoint, size: .zero)
        for node in nodes {
            box = box.union(node.inPoint).union(node.anchor).union(node.outPoint)
        }
        return box
    }

    public var length: Double { segments.reduce(0) { $0 + $1.length } }

    public func transformed(_ t: Transform) -> PathData {
        let result = PathData(nodes: nodes.map { $0.transformed(t) }, closed: closed)
        // Without turn or slant the box of the copy is this one's carried along,
        // which spares solving every curve again.
        if t.b == 0, t.c == 0, let known = cache.bounds.withLock({ $0 }) {
            let box = Rect(t.apply(known.origin), t.apply(Vec2(known.maxX, known.maxY)))
            result.cache.bounds.withLock { $0 = box }
        }
        return result
    }

    public func reversed() -> PathData {
        PathData(nodes: nodes.reversed().map { $0.flipped() }, closed: closed)
    }

    public func flattened(tolerance: Double) -> [Vec2] {
        guard let first = nodes.first else { return [] }
        var points = [first.anchor]
        for i in 0..<segmentCount { segment(i).flatten(tolerance: tolerance, into: &points) }
        return points
    }

    // MARK: Containment

    /// Winding number and crossing count of the contour around `point`.
    /// Open contours are treated as implicitly closed, as filling does.
    static func winding(of point: Vec2, in polygon: [Vec2]) -> (winding: Int, crossings: Int) {
        var winding = 0
        var crossings = 0
        guard polygon.count > 1 else { return (0, 0) }
        var a = polygon[polygon.count - 1]
        for b in polygon {
            if (a.y <= point.y) != (b.y <= point.y) {
                let x = a.x + (point.y - a.y) / (b.y - a.y) * (b.x - a.x)
                if x > point.x {
                    crossings += 1
                    winding += b.y > a.y ? 1 : -1
                }
            }
            a = b
        }
        return (winding, crossings)
    }

    /// Fill test over several contours that share one fill rule.
    public static func contains(_ point: Vec2, paths: [PathData], fillRule: FillRule, tolerance: Double = 0.1) -> Bool {
        var winding = 0
        var crossings = 0
        for path in paths {
            // A contour adds nothing for a point outside its box. To the left of
            // it the ray crosses twice as often one way as the other.
            guard let box = path.bounds?.expanded(by: 1e-9), box.contains(point) else { continue }
            let w = Self.winding(of: point, in: path.flattened(tolerance: tolerance))
            winding += w.winding
            crossings += w.crossings
        }
        return fillRule == .evenOdd ? crossings % 2 != 0 : winding != 0
    }

    public func contains(_ point: Vec2, fillRule: FillRule = .nonZero) -> Bool {
        Self.contains(point, paths: [self], fillRule: fillRule)
    }

    /// True when the outline crosses or lies inside `rect`.
    public func intersects(_ rect: Rect) -> Bool {
        if segmentCount == 0 { return nodes.contains { rect.contains($0.anchor) } }
        return (0..<segmentCount).contains { segment($0).intersects(rect) }
    }

    public struct Location: Hashable, Sendable {
        public var segment: Int
        public var t: Double
        public var point: Vec2
        public var distance: Double
    }

    /// Closest point on the outline.
    public func nearest(to target: Vec2) -> Location? {
        var best: Location?
        for i in 0..<segmentCount {
            let s = segment(i)
            if let best {
                let box = s.controlBounds
                let dx = max(box.minX - target.x, 0, target.x - box.maxX)
                let dy = max(box.minY - target.y, 0, target.y - box.maxY)
                if (dx * dx + dy * dy).squareRoot() > best.distance { continue }
            }
            let n = s.nearest(to: target)
            if best == nil || n.distance < best!.distance {
                best = Location(segment: i, t: n.t, point: n.point, distance: n.distance)
            }
        }
        return best
    }

    // MARK: Editing

    /// Inserts a node on segment `index` without changing the outline.
    /// Returns the new path and the index of the inserted node.
    public func insertingNode(segment index: Int, at t: Double) -> (path: PathData, nodeIndex: Int) {
        let (left, right) = segment(index).split(at: t)
        var result = self
        let next = (index + 1) % nodes.count
        result.nodes[index].outPoint = left.c1
        result.nodes[next].inPoint = right.c2
        let node = BezierNode(inPoint: left.c2, anchor: left.p1, outPoint: right.c1)
        result.nodes.insert(node, at: index + 1)
        return (result, index + 1)
    }

    /// Adds a node at the middle of every segment.
    public func addingMidpointNodes() -> PathData {
        var result = self
        for index in (0..<segmentCount).reversed() {
            result = result.insertingNode(segment: index, at: 0.5).path
        }
        return result
    }

    /// Opens a closed path at `index`, or divides an open path in two.
    public func splitting(atNode index: Int) -> [PathData] {
        guard nodes.indices.contains(index) else { return [self] }
        if closed {
            var rotated = Array(nodes[index...]) + Array(nodes[..<index])
            rotated.append(nodes[index])
            return [PathData(nodes: rotated, closed: false)]
        }
        guard index > 0, index < nodes.count - 1 else { return [self] }
        return [
            PathData(nodes: Array(nodes[...index]), closed: false),
            PathData(nodes: Array(nodes[index...]), closed: false),
        ]
    }

    /// Splits at a point along a segment.
    public func splitting(segment index: Int, at t: Double) -> [PathData] {
        let inserted = insertingNode(segment: index, at: t)
        return inserted.path.splitting(atNode: inserted.nodeIndex)
    }

    /// Removes a node, keeping at least two.
    public func removingNodes(_ indices: Set<Int>) -> PathData {
        var result = self
        for i in indices.sorted(by: >) where result.nodes.indices.contains(i) && result.nodes.count > 2 {
            result.nodes.remove(at: i)
        }
        if result.nodes.count < 3 { result.closed = false }
        return result
    }

    /// Closes the path, merging coincident end nodes.
    public func closing() -> PathData {
        guard nodes.count > 1 else { return self }
        var result = self
        let first = nodes[0]
        let last = nodes[nodes.count - 1]
        if first.anchor.distance(to: last.anchor) < 1e-4 {
            result.nodes[0] = BezierNode(inPoint: last.inPoint, anchor: first.anchor, outPoint: first.outPoint)
            result.nodes.removeLast()
        }
        result.closed = result.nodes.count > 1
        return result
    }

    /// Joins two open paths at their closest ends, translating `other` to meet.
    public func joined(with other: PathData) -> PathData { joining(other).path }

    /// The same, with `other` as it was moved.
    public func joining(_ other: PathData) -> (path: PathData, moved: PathData) {
        guard let myFirst = nodes.first, let myLast = nodes.last,
              let theirFirst = other.nodes.first, let theirLast = other.nodes.last else {
            return (nodes.isEmpty ? other : self, other)
        }
        var reverseMine = true
        var reverseTheirs = false
        var best = myFirst.anchor.distance(to: theirFirst.anchor)
        if myFirst.anchor.distance(to: theirLast.anchor) < best {
            best = myFirst.anchor.distance(to: theirLast.anchor)
            reverseTheirs = true
        }
        if theirFirst.anchor.distance(to: myLast.anchor) < best {
            best = theirFirst.anchor.distance(to: myLast.anchor)
            reverseMine = false
            reverseTheirs = false
        }
        if theirLast.anchor.distance(to: myLast.anchor) < best {
            reverseMine = false
            reverseTheirs = true
        }

        let base = reverseMine ? reversed().nodes : nodes
        let adding = reverseTheirs ? other.reversed().nodes : other.nodes
        let delta = Transform.translation(base[base.count - 1].anchor - adding[0].anchor)

        var result = Array(base.dropLast())
        let joint = adding[0].transformed(delta)
        result.append(BezierNode(inPoint: base[base.count - 1].inPoint, anchor: joint.anchor, outPoint: joint.outPoint))
        result.append(contentsOf: adding.dropFirst().map { $0.transformed(delta) })

        var closed = false
        if result.count > 2, result[0].anchor.distance(to: result[result.count - 1].anchor) < 0.5 {
            let last = result.removeLast()
            result[0] = BezierNode(inPoint: last.inPoint, anchor: result[0].anchor, outPoint: result[0].outPoint)
            closed = true
        }
        return (PathData(nodes: result, closed: closed), other.transformed(delta))
    }

    /// Toggles a node between corner and smooth, or retracts one handle.
    public func convertingNode(_ index: Int, handle: BezierNode.Handle?) -> PathData {
        guard nodes.indices.contains(index) else { return self }
        var result = self
        let node = nodes[index]
        switch handle {
        case .in:
            result.nodes[index] = node.removingInHandle()
        case .out:
            result.nodes[index] = node.removingOutHandle()
        case nil:
            if node.hasInPoint || node.hasOutPoint {
                result.nodes[index] = node.removingHandles()
            } else {
                let wraps = closed && nodes.count > 2
                let previous = index > 0 ? nodes[index - 1] : (wraps ? nodes[nodes.count - 1] : node)
                let next = index < nodes.count - 1 ? nodes[index + 1] : (wraps ? nodes[0] : node)
                let vector = (next.anchor - previous.anchor) / 4
                result.nodes[index] = BezierNode(inPoint: node.anchor - vector, anchor: node.anchor, outPoint: node.anchor + vector)
            }
        }
        return result
    }
}
