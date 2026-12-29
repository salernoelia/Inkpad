import CoreGraphics
import InkGeometry
import InkModel

/// Boolean operations through Core Graphics path algebra.
public struct CGPathBooleanEngine: PathBooleanEngine {
    public init() {}

    public func combine(_ shapes: [(contours: [PathData], rule: FillRule)], _ operation: BooleanOperation) -> [PathData] {
        var result: CGPath?
        for shape in shapes {
            // Resolve self-overlaps first so every operand is a clean area.
            let path = CGPath.make(shape.contours.map(Self.closed)).normalized(using: shape.rule.cgPathFillRule)
            guard let accumulated = result else {
                result = path
                continue
            }
            result = switch operation {
            case .union: accumulated.union(path, using: .winding)
            case .intersection: accumulated.intersection(path, using: .winding)
            case .subtract: accumulated.subtracting(path, using: .winding)
            case .exclude: accumulated.symmetricDifference(path, using: .winding)
            }
        }
        return Self.cleaned(result?.pathData ?? [])
    }

    public func pieces(_ contours: [PathData]) -> [[PathData]] {
        CGPath.make(contours.map(Self.closed)).componentsSeparated(using: .evenOdd)
            .map { Self.cleaned($0.pathData) }
            .filter { !$0.isEmpty }
    }

    public func outlineStroke(_ paths: [PathData], _ style: LineStyle) -> [PathData] {
        var shortened: [PathData] = []
        var arrows: [PathData] = []
        for path in paths {
            if style.hasArrow {
                let result = path.arrowedStroke(style)
                shortened.append(result.path)
                arrows += result.arrows
            } else {
                shortened.append(path)
            }
        }
        var line = CGPath.make(shortened)
        let dash = style.effectiveDash
        if !dash.isEmpty { line = line.copy(dashingWithPhase: 0, lengths: dash.map { CGFloat($0) }) }
        var area = line.copy(strokingWithWidth: style.width, lineCap: style.cap.cgLineCap,
                             lineJoin: style.join.cgLineJoin, miterLimit: LineStyle.miterLimit)
            .normalized(using: .winding)
        if !arrows.isEmpty {
            area = area.union(CGPath.make(arrows).normalized(using: .winding), using: .winding)
        }
        return Self.cleaned(area.pathData)
    }

    private static func closed(_ path: PathData) -> PathData {
        var path = path
        path.closed = true
        return path
    }

    /// Drops slivers left behind where edges nearly coincide.
    private static func cleaned(_ paths: [PathData]) -> [PathData] {
        paths.filter { path in
            guard path.nodes.count > 1, let bounds = path.bounds else { return false }
            return max(bounds.width, bounds.height) > 1e-3
        }
    }
}
