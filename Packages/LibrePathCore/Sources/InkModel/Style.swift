import Foundation
import InkGeometry

public enum Fill: Hashable, Sendable, Codable {
    case color(InkColor)
    case gradient(InkGradient)
    /// Kept out of line: elements are passed by value through every level of
    /// nested groups, and a thread's stack is small.
    indirect case pattern(PatternFill)

    public var color: InkColor? {
        if case .color(let c) = self { return c }
        return nil
    }

    public var gradient: InkGradient? {
        if case .gradient(let g) = self { return g }
        return nil
    }

    public var pattern: PatternFill? {
        if case .pattern(let p) = self { return p }
        return nil
    }

    /// A pattern's colours belong to its shared tile, so it is left as it is.
    public func mapColors(_ transform: (InkColor) -> InkColor) -> Fill {
        switch self {
        case .color(let c): .color(transform(c))
        case .gradient(let g): .gradient(g.mapColors(transform))
        case .pattern: self
        }
    }
}

/// Placement of a gradient relative to its object. `start` and `end` are in the
/// gradient's own space, which `transform` maps into the document.
public struct FillTransform: Hashable, Sendable, Codable {
    public var start: Vec2
    public var end: Vec2
    public var transform: Transform

    public init(start: Vec2, end: Vec2, transform: Transform = .identity) {
        self.start = start
        self.end = end
        self.transform = transform
    }

    /// Left to right across `rect`; radial gradients start at the centre.
    public static func `default`(for rect: Rect, centered: Bool) -> FillTransform {
        FillTransform(start: Vec2(centered ? rect.midX : rect.minX, rect.midY), end: Vec2(rect.maxX, rect.midY))
    }

    public var transformedStart: Vec2 { transform.apply(start) }
    public var transformedEnd: Vec2 { transform.apply(end) }

    public func applying(_ t: Transform) -> FillTransform {
        FillTransform(start: start, end: end, transform: transform.concatenating(t))
    }

    /// Moves one handle to a document-space point.
    public func moving(start newStart: Vec2? = nil, end newEnd: Vec2? = nil) -> FillTransform {
        guard let inverse = transform.inverted() else { return self }
        var result = self
        if let newStart { result.start = inverse.apply(newStart) }
        if let newEnd { result.end = inverse.apply(newEnd) }
        return result
    }
}

public enum LineCap: Int, Hashable, Sendable, Codable, CaseIterable {
    case butt = 0, round = 1, square = 2
}

public enum LineJoin: Int, Hashable, Sendable, Codable, CaseIterable {
    case miter = 0, round = 1, bevel = 2
}

public struct LineStyle: Hashable, Sendable, Codable {
    public var width: Double
    public var cap: LineCap
    public var join: LineJoin
    public var color: InkColor
    /// Alternating on and off lengths. Empty means solid.
    public var dash: [Double]
    public var startArrow: ArrowheadKind?
    public var endArrow: ArrowheadKind?
    /// How the width changes along the path. Such a stroke has round joins and neither dashes nor arrows.
    public var profile: WidthProfile?
    /// Tiles along the path in place of the colour, again without dashes and arrows.
    @OutOfLine public var brush: PathBrush?

    public init(width: Double = 1, cap: LineCap = .butt, join: LineJoin = .round, color: InkColor = .black,
                dash: [Double] = [], startArrow: ArrowheadKind? = nil, endArrow: ArrowheadKind? = nil, profile: WidthProfile? = nil,
                brush: PathBrush? = nil) {
        self.width = width
        self.cap = cap
        self.join = join
        self.color = color
        self.dash = dash
        self.startArrow = startArrow
        self.endArrow = endArrow
        self.profile = profile
        self.brush = brush
    }

    public static let miterLimit = 10.0

    public var willRender: Bool { width > 0 && color.alpha > 0 }
    public var hasArrow: Bool { startArrow != nil || endArrow != nil }

    public var withoutArrows: LineStyle {
        var copy = self
        copy.startArrow = nil
        copy.endArrow = nil
        return copy
    }

    /// For a new outline, on which widths and arrows would end up anywhere.
    public var uniform: LineStyle {
        var copy = withoutArrows
        copy.profile = nil
        return copy
    }

    /// For outlines that are not lines someone drew, such as those of letters.
    public var plain: LineStyle {
        var copy = uniform
        copy.brush = nil
        return copy
    }

    /// What is painted: a changing width leaves no room for dashes and arrows, which are only remembered.
    public var painted: LineStyle {
        guard profile != nil || brush != nil else { return self }
        var copy = withoutArrows
        copy.dash = []
        copy.join = .round
        return copy
    }

    /// How far the stroke extends to either side at its widest.
    public var reach: Double { width / 2 * (profile?.widest ?? 1) }

    /// The stroke for a path that runs the other way.
    public var reversed: LineStyle {
        var copy = self
        copy.profile = profile?.reversed
        return copy
    }

    public var swappingArrows: LineStyle {
        var copy = self
        copy.startArrow = endArrow
        copy.endArrow = startArrow
        return copy
    }

    /// The dash list in the form a renderer needs: trailing zeros dropped, even
    /// count, and no zero lengths unless round caps turn them into dots.
    public var effectiveDash: [Double] {
        var dashes = dash.map { max(0, $0) }
        guard dashes.reduce(0, +) > 0 else { return [] }
        while let last = dashes.last, Int(last) == 0 { dashes.removeLast() }
        if dashes.count % 2 == 1 { dashes += dashes }
        if cap != .round { dashes = dashes.map { $0 == 0 ? 0.1 : $0 } }
        return dashes
    }
}

public struct DropShadow: Hashable, Sendable, Codable {
    public var color: InkColor
    public var radius: Double
    public var offset: Double
    /// Radians, measured clockwise from the positive x axis in document space.
    public var angle: Double

    public init(color: InkColor = InkColor(white: 0, alpha: 0.333), radius: Double = 10, offset: Double = 10,
                angle: Double = Double.pi / 2) {
        self.color = color
        self.radius = radius
        self.offset = offset
        self.angle = angle
    }

    public var offsetVector: Vec2 { .polar(radius: offset, angle: angle) }

    /// The area covered by `rect` and its shadow.
    public func expanding(_ rect: Rect) -> Rect {
        rect.union(rect.expanded(by: radius).offsetBy(offsetVector))
    }
}

/// Raw values match `CGBlendMode`, which legacy documents store.
public enum InkBlendMode: Int, Hashable, Sendable, Codable, CaseIterable {
    case normal = 0, multiply, screen, overlay, darken, lighten, colorDodge, colorBurn
    case softLight, hardLight, difference, exclusion, hue, saturation, color, luminosity

    /// The CSS `mix-blend-mode` name.
    public var svgName: String {
        switch self {
        case .normal: "normal"
        case .multiply: "multiply"
        case .screen: "screen"
        case .overlay: "overlay"
        case .darken: "darken"
        case .lighten: "lighten"
        case .colorDodge: "color-dodge"
        case .colorBurn: "color-burn"
        case .softLight: "soft-light"
        case .hardLight: "hard-light"
        case .difference: "difference"
        case .exclusion: "exclusion"
        case .hue: "hue"
        case .saturation: "saturation"
        case .color: "color"
        case .luminosity: "luminosity"
        }
    }

    public init?(svgName: String) {
        guard let match = Self.allCases.first(where: { $0.svgName == svgName }) else { return nil }
        self = match
    }
}

public struct Style: Hashable, Sendable, Codable {
    public var fill: Fill?
    public var fillTransform: FillTransform?
    public var stroke: LineStyle?
    public var fillRule: FillRule
    /// A non-nil list makes the shape a clipping mask around these elements.
    public var masked: [Element]?

    public init(fill: Fill? = nil, fillTransform: FillTransform? = nil, stroke: LineStyle? = nil,
                fillRule: FillRule = .nonZero, masked: [Element]? = nil) {
        self.fill = fill
        self.fillTransform = fillTransform
        self.stroke = stroke
        self.fillRule = fillRule
        self.masked = masked
    }

    public var isMasking: Bool { masked != nil }

    /// The stroke, only if it would paint something.
    public var visibleStroke: LineStyle? {
        guard let stroke, stroke.willRender else { return nil }
        return stroke.painted
    }

    /// The patterns this style refers to.
    public var patternIDs: [PatternID] { [fill?.pattern?.pattern, stroke?.brush?.pattern].compactMap(\.self) }

    public var paintsAnything: Bool { fill != nil || visibleStroke != nil || masked != nil }

    /// Fill, transform and stroke without mask contents, for copying between objects.
    public var appearance: Style {
        Style(fill: fill, fillTransform: fillTransform, stroke: stroke, fillRule: fillRule)
    }
}
