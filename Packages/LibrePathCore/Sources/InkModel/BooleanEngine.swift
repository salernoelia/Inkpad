import InkGeometry

public enum BooleanOperation: Sendable, CaseIterable {
    case union, intersection, subtract, exclude
}

/// Area operations on outlines. Implemented per platform.
public protocol PathBooleanEngine: Sendable {
    /// Combines shapes left to right; for `subtract` the first shape loses all
    /// the others. Each shape is a set of contours with its own fill rule.
    /// The result's contours never cross, so it fills correctly with even-odd.
    func combine(_ shapes: [(contours: [PathData], rule: FillRule)], _ operation: BooleanOperation) -> [PathData]

    /// Splits an area into its separate pieces, each with its own holes.
    func pieces(_ contours: [PathData]) -> [[PathData]]

    /// The area painted by stroking `paths`, including dashes and arrowheads.
    func outlineStroke(_ paths: [PathData], _ style: LineStyle) -> [PathData]
}

/// For contexts with no area engine: boolean commands simply do nothing.
public struct UnavailablePathBooleanEngine: PathBooleanEngine {
    public init() {}
    public func combine(_ shapes: [(contours: [PathData], rule: FillRule)], _ operation: BooleanOperation) -> [PathData] { [] }
    public func outlineStroke(_ paths: [PathData], _ style: LineStyle) -> [PathData] { [] }
    public func pieces(_ contours: [PathData]) -> [[PathData]] { [] }
}
