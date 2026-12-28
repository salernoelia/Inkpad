import Foundation

/// An anchor point with its two control handles. A handle equal to the anchor
/// is retracted.
public struct BezierNode: Hashable, Sendable, Codable {
    public var inPoint: Vec2
    public var anchor: Vec2
    public var outPoint: Vec2

    public init(inPoint: Vec2, anchor: Vec2, outPoint: Vec2) {
        self.inPoint = inPoint
        self.anchor = anchor
        self.outPoint = outPoint
    }

    public init(_ anchor: Vec2) {
        self.init(inPoint: anchor, anchor: anchor, outPoint: anchor)
    }

    public enum Handle: Hashable, Sendable {
        case `in`, out
    }

    public enum Reflection: Hashable, Sendable {
        /// Handles mirror each other in direction and length.
        case mirror
        /// Handles stay independent.
        case independent
        /// Handles stay collinear and keep their own lengths.
        case collinear
    }

    public var hasInPoint: Bool { inPoint != anchor }
    public var hasOutPoint: Bool { outPoint != anchor }

    public var isCorner: Bool {
        guard hasInPoint, hasOutPoint else { return true }
        return !Vec2.collinear(inPoint, anchor, outPoint)
    }

    /// The reflection behaviour implied by the current handle positions.
    public var reflectionMode: Reflection {
        let a = anchor + (inPoint - anchor).normalized
        let b = anchor + (outPoint - anchor).normalized
        let area = abs(anchor.x * (a.y - b.y) + a.x * (b.y - anchor.y) + b.x * (anchor.y - a.y))
        return (area < 1e-3 && inPoint != outPoint) ? .collinear : .independent
    }

    /// Returns a node with one handle moved, adjusting the other per `reflection`.
    public func movingHandle(_ handle: Handle, to point: Vec2, reflection: Reflection) -> BezierNode {
        var result = self
        switch handle {
        case .in:
            result.inPoint = point
            switch reflection {
            case .mirror:
                result.outPoint = anchor + (anchor - point)
            case .collinear:
                let direction = (anchor - point).normalized
                if direction != .zero {
                    result.outPoint = anchor + direction * (outPoint - anchor).length
                }
            case .independent:
                break
            }
        case .out:
            result.outPoint = point
            switch reflection {
            case .mirror:
                result.inPoint = anchor + (anchor - point)
            case .collinear:
                let direction = (anchor - point).normalized
                if direction != .zero {
                    result.inPoint = anchor + direction * (inPoint - anchor).length
                }
            case .independent:
                break
            }
        }
        return result
    }

    /// Sets the in handle to the mirror image of `point`; used when closing a path.
    public func settingMirroredInPoint(_ point: Vec2, reflection: Reflection) -> BezierNode {
        movingHandle(.in, to: anchor + (anchor - point), reflection: reflection)
    }

    public func removingHandles() -> BezierNode { BezierNode(anchor) }
    public func removingInHandle() -> BezierNode { BezierNode(inPoint: anchor, anchor: anchor, outPoint: outPoint) }
    public func removingOutHandle() -> BezierNode { BezierNode(inPoint: inPoint, anchor: anchor, outPoint: anchor) }

    /// The node with in and out handles swapped, for reversing a path.
    public func flipped() -> BezierNode { BezierNode(inPoint: outPoint, anchor: anchor, outPoint: inPoint) }

    public func transformed(_ t: Transform) -> BezierNode {
        BezierNode(inPoint: t.apply(inPoint), anchor: t.apply(anchor), outPoint: t.apply(outPoint))
    }
}
