import CoreGraphics
import InkGeometry
import InkModel
import Synchronization

extension Vec2 {
    public var cgPoint: CGPoint { CGPoint(x: x, y: y) }
    public init(_ p: CGPoint) { self.init(Double(p.x), Double(p.y)) }
}

extension Size2 {
    public var cgSize: CGSize { CGSize(width: width, height: height) }
    public init(_ s: CGSize) { self.init(Double(s.width), Double(s.height)) }
}

extension Rect {
    public var cgRect: CGRect { CGRect(x: minX, y: minY, width: width, height: height) }
    public init(_ r: CGRect) { self.init(x: Double(r.origin.x), y: Double(r.origin.y), width: Double(r.width), height: Double(r.height)) }
}

extension Transform {
    public var cgAffineTransform: CGAffineTransform { CGAffineTransform(a: a, b: b, c: c, d: d, tx: tx, ty: ty) }
    public init(_ t: CGAffineTransform) { self.init(a: t.a, b: t.b, c: t.c, d: t.d, tx: t.tx, ty: t.ty) }
}

extension CGMutablePath {
    public func add(_ path: PathData) {
        guard let first = path.nodes.first else { return }
        move(to: first.anchor.cgPoint)
        for i in 0..<path.segmentCount {
            let s = path.segment(i)
            if s.isLine {
                // Closing a line segment is left to closeSubpath.
                if !(path.closed && i == path.segmentCount - 1) { addLine(to: s.p1.cgPoint) }
            } else {
                addCurve(to: s.p1.cgPoint, control1: s.c1.cgPoint, control2: s.c2.cgPoint)
            }
        }
        if path.closed { closeSubpath() }
    }
}

extension CGPath {
    /// Every tile and frame asks for the same outlines, so large ones are kept.
    public static func make(_ paths: [PathData]) -> CGPath {
        PathCache.shared.path(for: paths)
    }

    fileprivate static func build(_ paths: [PathData]) -> CGPath {
        let result = CGMutablePath()
        for path in paths { result.add(path) }
        return result
    }

    /// Converts back to node form. Quadratic curves are raised to cubics.
    public var pathData: [PathData] {
        var result: [PathData] = []
        var nodes: [BezierNode] = []
        var current = Vec2.zero
        var start = Vec2.zero

        func finish(closed: Bool) {
            defer { nodes = [] }
            guard nodes.count > 1 else { return }
            var path = PathData(nodes: nodes, closed: false)
            if closed { path = path.closing() }
            result.append(path)
        }

        func curve(_ c1: Vec2, _ c2: Vec2, _ end: Vec2) {
            if nodes.isEmpty { nodes = [BezierNode(current)] }
            nodes[nodes.count - 1].outPoint = c1
            nodes.append(BezierNode(inPoint: c2, anchor: end, outPoint: end))
            current = end
        }

        applyWithBlock { element in
            let points = element.pointee.points
            switch element.pointee.type {
            case .moveToPoint:
                finish(closed: false)
                current = Vec2(points[0])
                start = current
                nodes = [BezierNode(current)]
            case .addLineToPoint:
                let end = Vec2(points[0])
                if nodes.isEmpty { nodes = [BezierNode(current)] }
                if end.distance(to: current) > 1e-9 {
                    nodes.append(BezierNode(end))
                    current = end
                }
            case .addQuadCurveToPoint:
                let q = Vec2(points[0])
                let end = Vec2(points[1])
                curve(current + (q - current) * (2.0 / 3), end + (q - end) * (2.0 / 3), end)
            case .addCurveToPoint:
                curve(Vec2(points[0]), Vec2(points[1]), Vec2(points[2]))
            case .closeSubpath:
                finish(closed: true)
                current = start
            @unknown default:
                break
            }
        }
        finish(closed: false)
        return result
    }
}

/// Recently built paths, found again by where their data lives. An entry holds
/// on to that data, so the address cannot be given to anything else, and a later
/// edit of the original copies it instead of changing what is cached.
private final class PathCache: Sendable {
    static let shared = PathCache()

    private struct Key: Hashable {
        var address: UInt
        var count: Int
        /// Set for a single contour, which is found by its nodes because the
        /// array around it is made anew each time.
        var closed: Bool?
    }

    /// Unchecked for the CGPath, which is immutable once built.
    private struct Entry: @unchecked Sendable {
        var paths: [PathData]
        var path: CGPath
        var nodes: Int
        var used: Int
    }

    private struct State {
        var entries: [Key: Entry] = [:]
        var nodes = 0
        var clock = 0
    }

    /// Fewer nodes than this are built faster than they are looked up.
    private static let smallest = 64
    /// Bounds the memory held, at roughly a hundred bytes a node.
    private static let budget = 600_000

    private let state = Mutex(State())

    func path(for paths: [PathData]) -> CGPath {
        let single = paths.count == 1 ? paths[0] : nil
        if paths.isEmpty || (single.map { $0.nodes.count < Self.smallest } ?? false) { return CGPath.build(paths) }
        let key = if let single {
            Key(address: single.nodes.withUnsafeBufferPointer { UInt(bitPattern: $0.baseAddress) },
                count: single.nodes.count, closed: single.closed)
        } else {
            Key(address: paths.withUnsafeBufferPointer { UInt(bitPattern: $0.baseAddress) },
                count: paths.count, closed: nil)
        }
        let known: CGPath? = state.withLock { state in
            guard var entry = state.entries[key] else { return nil }
            state.clock += 1
            entry.used = state.clock
            state.entries[key] = entry
            return entry.path
        }
        if let known { return known }
        // Built outside the lock, so that other tiles are not kept waiting.
        let built = CGPath.build(paths)
        let nodes = paths.reduce(0) { $0 + $1.nodes.count }
        guard nodes >= Self.smallest, nodes <= Self.budget else { return built }
        let entry = Entry(paths: paths, path: built, nodes: nodes, used: 0)
        state.withLock { state in
            var entry = entry
            state.clock += 1
            entry.used = state.clock
            if let other = state.entries.updateValue(entry, forKey: key) {
                state.nodes -= other.nodes
            }
            state.nodes += nodes
            guard state.nodes > Self.budget else { return }
            // Well below the limit, so that this does not run for every path.
            for (old, entry) in state.entries.sorted(by: { $0.value.used < $1.value.used }) {
                guard state.nodes > Self.budget * 3 / 4 else { break }
                state.entries[old] = nil
                state.nodes -= entry.nodes
            }
        }
        return built
    }
}

extension InkColor {
    public var cgColor: CGColor {
        let c = rgb
        return CGColor(srgbRed: c.red, green: c.green, blue: c.blue, alpha: alpha)
    }
}

extension InkBlendMode {
    public var cgBlendMode: CGBlendMode { CGBlendMode(rawValue: Int32(rawValue)) ?? .normal }
}

extension LineCap {
    public var cgLineCap: CGLineCap {
        switch self {
        case .butt: .butt
        case .round: .round
        case .square: .square
        }
    }
}

extension LineJoin {
    public var cgLineJoin: CGLineJoin {
        switch self {
        case .miter: .miter
        case .round: .round
        case .bevel: .bevel
        }
    }
}

extension FillRule {
    public var cgPathFillRule: CGPathFillRule { self == .evenOdd ? .evenOdd : .winding }
}
