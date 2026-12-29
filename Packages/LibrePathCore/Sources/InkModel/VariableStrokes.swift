import InkGeometry
import Synchronization

extension VariableStroke {
    init(_ stroke: LineStyle, profile: WidthProfile, tolerance: Double) {
        let cap: Cap = switch stroke.cap {
        case .butt: .butt
        case .round: .round
        case .square: .square
        }
        self.init(width: stroke.width, profile: profile, cap: cap, tolerance: tolerance)
    }
}

extension LineStyle {
    /// The area of a stroke of changing width, in pieces to be filled together with the non-zero rule.
    /// Nil for a stroke that has one width.
    public func variablePieces(of paths: [PathData], tolerance: Double) -> [PathData]? {
        guard let profile else { return nil }
        let stroke = VariableStroke(self, profile: profile, tolerance: tolerance)
        return paths.flatMap(stroke.outline)
    }
}

extension PathBooleanEngine {
    /// The area painted by any stroke, also one of changing width.
    public func strokeArea(_ paths: [PathData], _ stroke: LineStyle, tolerance: Double = 0.05) -> [PathData] {
        guard let pieces = stroke.painted.variablePieces(of: paths, tolerance: tolerance) else {
            return outlineStroke(paths, stroke)
        }
        return pieces.isEmpty ? [] : combine([(pieces, .nonZero)], .union)
    }
}

/// Remembers the outlines of strokes that are not simply handed to the renderer, since the same ones
/// are drawn again with every scroll.
final class StrokeCache: Sendable {
    static let shared = StrokeCache()

    private struct Key: Hashable {
        var paths: [PathData]
        var width: Double
        var cap: LineCap
        var profile: WidthProfile?
        var tolerance: Double
    }

    private let entries = Mutex<[Key: [PathData]]>([:])
    private let limit = 1024

    func pieces(of paths: [PathData], _ stroke: LineStyle, tolerance: Double) -> [PathData] {
        let key = Key(paths: paths, width: stroke.width, cap: stroke.cap, profile: stroke.profile, tolerance: tolerance)
        if let known = entries.withLock({ $0[key] }) { return known }
        let result = stroke.variablePieces(of: paths, tolerance: tolerance) ?? []
        entries.withLock {
            if $0.count >= limit { $0.removeAll() }
            $0[key] = result
        }
        return result
    }
}

/// Ready-made ways for a line to swell and taper.
public enum WidthPreset: String, CaseIterable, Hashable, Sendable {
    case uniform, taperStart, taperEnd, taperBoth, lens, brush

    /// Nil for the plain line.
    public var profile: WidthProfile? {
        let stops: [(Double, Double)] = switch self {
        case .uniform: []
        case .taperStart: [(0, 0), (1, 1)]
        case .taperEnd: [(0, 1), (1, 0)]
        case .taperBoth: [(0, 0), (0.2, 1), (0.8, 1), (1, 0)]
        case .lens: [(0, 0), (0.5, 1), (1, 0)]
        case .brush: [(0, 0.15), (0.12, 0.9), (0.4, 0.55), (0.72, 1), (1, 0.05)]
        }
        return WidthProfile(stops.map { .init($0.0, $0.1) })
    }

    /// The preset a profile came from, if it was not changed since.
    public init?(_ profile: WidthProfile?) {
        guard let match = Self.allCases.first(where: { $0.profile == profile }) else { return nil }
        self = match
    }
}

extension Element {
    /// Turns the direction of every contour around. The line looks the same, whichever way it runs.
    public mutating func reverseContours() {
        guard var style else { return }
        style.stroke = style.stroke?.reversed
        switch content {
        case .path(let path, _): content = .path(path.reversed(), style)
        case .compoundPath(let paths, _): content = .compoundPath(paths.map { $0.reversed() }, style)
        case .textOnPath(let path, let run, _): content = .textOnPath(path.reversed(), run, style)
        case .text, .image, .group, .replica: break
        }
    }

    /// Replaces the path by one made of those of `sources`, whose widths it takes along.
    public mutating func takePath(_ path: PathData, from sources: [Element]) {
        self.path = path
        guard style?.stroke != nil else { return }
        let known = sources.compactMap { source in source.path.map { ($0, source.style?.stroke?.profile) } }
        style?.stroke?.profile = WidthProfile.carried(from: known, to: path)
    }
}
