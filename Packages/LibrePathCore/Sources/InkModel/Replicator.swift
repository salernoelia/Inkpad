import Foundation
import InkGeometry

/// How a replica repeats its sources. Copies are derived when drawn; only the
/// sources are stored.
public struct Replicator: Hashable, Sendable, Codable {
    public enum Layout: Hashable, Sendable, Codable {
        /// `order` turns about `origin`, each also mirrored across the axis at
        /// `angle` when `reflect` is set.
        case symmetry(origin: Vec2, angle: Double, order: Int, reflect: Bool)
        /// `stagger` shifts every other row by that fraction of a column.
        case grid(columns: Int, rows: Int, step: Vec2, stagger: Double)
        /// Copies about `center`, spread over `sweep` radians.
        case radial(center: Vec2, count: Int, sweep: Double)
    }

    public var layout: Layout
    /// Maps the layout's own space into the document, so that scaling or
    /// skewing the whole object keeps the copies where they belong.
    public var frame: Transform
    /// Open paths that end on the mirror line are welded to their twin when the
    /// copies are turned into ordinary paths.
    public var join: Bool

    public init(_ layout: Layout, frame: Transform = .identity, join: Bool = false) {
        self.layout = layout
        self.frame = frame
        self.join = join
    }

    public static let maximumOrder = 64
    public static let maximumSide = 50
    public static let maximumCopies = 500

    private static func clamp(_ value: Int, _ upper: Int) -> Int { min(upper, max(1, value)) }

    /// One transform per copy in the document. The first leaves the source
    /// where it is.
    public var transforms: [Transform] {
        let local: [Transform]
        switch layout {
        case .symmetry(let origin, let angle, let order, let reflect):
            let turns = Self.clamp(order, Self.maximumOrder)
            let mirror = Self.reflection(origin: origin, angle: angle)
            var result: [Transform] = []
            for k in 0..<turns {
                let turn: Transform = k == 0 ? .identity : .rotation(2 * .pi * Double(k) / Double(turns), around: origin)
                result.append(turn)
                if reflect { result.append(mirror.concatenating(turn)) }
            }
            local = result
        case .grid(let columns, let rows, let step, let stagger):
            let across = Self.clamp(columns, Self.maximumSide)
            let down = min(Self.clamp(rows, Self.maximumSide), max(1, Self.maximumCopies / across))
            local = (0..<down).flatMap { row in
                (0..<across).map { column in
                    let shift = row % 2 == 1 ? stagger * step.x : 0
                    return Transform.translation(Double(column) * step.x + shift, Double(row) * step.y)
                }
            }
        case .radial(let center, let count, let sweep):
            let copies = Self.clamp(count, Self.maximumCopies)
            let full = abs(abs(sweep) - 2 * .pi) < 1e-6
            // A full turn leaves out the copy that would land on the source.
            let step = copies > 1 ? sweep / Double(full ? copies : copies - 1) : 0
            local = (0..<copies).map { $0 == 0 ? .identity : .rotation(step * Double($0), around: center) }
        }
        guard !frame.isIdentity, let inverse = frame.inverted() else { return local }
        return local.map { $0.isIdentity ? .identity : inverse.concatenating($0).concatenating(frame) }
    }

    /// The reflection across the line through `origin` at `angle`.
    public static func reflection(origin: Vec2, angle: Double) -> Transform {
        let c = cos(2 * angle)
        let s = sin(2 * angle)
        let linear = Transform(a: c, b: s, c: s, d: -c, tx: 0, ty: 0)
        return Transform.translation(-origin).concatenating(linear).concatenating(.translation(origin))
    }

    public var isSymmetry: Bool {
        if case .symmetry = layout { return true }
        return false
    }

    /// Mirror lines through the origin, in document space, for drawing and for
    /// welding paths.
    public var axes: [(origin: Vec2, direction: Vec2)] {
        guard case .symmetry(let origin, let angle, let order, let reflect) = layout else { return [] }
        let turns = Self.clamp(order, Self.maximumOrder)
        let count = reflect ? turns : turns == 1 ? 0 : turns
        let step = reflect ? .pi / Double(turns) : 2 * .pi / Double(turns)
        return (0..<count).map { k in
            let direction = frame.applyVector(.polar(radius: 1, angle: angle + step * Double(k))).normalized
            return (frame.apply(origin), direction)
        }
    }
}

extension PathData {
    /// Joins an open path to its mirror image where it ends on the mirror line:
    /// half a vase becomes a whole one. Nil when neither end is on the line.
    public func welded(across reflection: Transform, tolerance: Double) -> PathData? {
        guard !closed, nodes.count > 1 else { return nil }
        func onAxis(_ node: BezierNode) -> Bool {
            node.anchor.distance(to: reflection.apply(node.anchor)) <= tolerance * 2
        }
        var path = self
        let startsOnAxis = onAxis(nodes[0])
        let endsOnAxis = onAxis(nodes[nodes.count - 1])
        guard startsOnAxis || endsOnAxis else { return nil }
        if !endsOnAxis { path = path.reversed() }

        let count = path.nodes.count
        let twin = path.transformed(reflection).reversed()
        /// The anchor exactly on the line, keeping the handle on each side.
        func merged(_ own: BezierNode, _ into: Vec2, _ out: Vec2) -> BezierNode {
            let anchor = Vec2.midpoint(own.anchor, reflection.apply(own.anchor))
            let shift = anchor - own.anchor
            return BezierNode(inPoint: into + shift, anchor: anchor, outPoint: out + shift)
        }
        let end = merged(path.nodes[count - 1], path.nodes[count - 1].inPoint, twin.nodes[0].outPoint)
        var result = Array(path.nodes.dropLast())
        result.append(end)
        if startsOnAxis && endsOnAxis {
            result += twin.nodes.dropFirst().dropLast()
            result[0] = merged(path.nodes[0], twin.nodes[count - 1].inPoint, path.nodes[0].outPoint)
            return PathData(nodes: result, closed: true)
        }
        result += twin.nodes.dropFirst()
        return PathData(nodes: result, closed: false)
    }
}
