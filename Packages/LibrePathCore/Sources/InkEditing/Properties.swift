import InkGeometry
import InkModel

/// One change made from an inspector.
public enum StyleChange: Hashable, Sendable {
    case fill(Fill?)
    case strokeVisible(Bool)
    case strokeColor(InkColor)
    case strokeWidth(Double)
    case strokeCap(LineCap)
    case strokeJoin(LineJoin)
    case dash([Double])
    case startArrow(ArrowheadKind?)
    case endArrow(ArrowheadKind?)
    case strokeProfile(WidthProfile?)
    case strokeBrush(PathBrush?)
    case opacity(Double)
    case blendMode(InkBlendMode)
    case shadowVisible(Bool)
    case shadowColor(InkColor)
    case shadowAngle(Double)
    case shadowOffset(Double)
    case shadowRadius(Double)
    case fontName(String)
    case fontSize(Double)
    case textAlignment(TextAlign)

    var name: String {
        switch self {
        case .fill: "Change Fill"
        case .strokeVisible, .strokeColor, .strokeWidth, .strokeCap, .strokeJoin, .dash, .startArrow, .endArrow,
             .strokeProfile, .strokeBrush:
            "Change Stroke"
        case .opacity: "Change Opacity"
        case .blendMode: "Change Blend Mode"
        case .shadowVisible, .shadowColor, .shadowAngle, .shadowOffset, .shadowRadius: "Change Shadow"
        case .fontName, .fontSize, .textAlignment: "Change Text"
        }
    }
}

/// What inspectors display: the first selected object, or the defaults.
public struct InspectedStyle: Equatable, Sendable {
    public var fill: Fill?
    public var stroke: LineStyle
    public var strokeVisible: Bool
    public var opacity: Double
    public var blendMode: InkBlendMode
    public var shadow: DropShadow
    public var shadowVisible: Bool
    public var fontName: String
    public var fontSize: Double
    public var alignment: TextAlign
    public var hasText: Bool
}

extension Editor {
    public var inspectedStyle: InspectedStyle {
        var result = InspectedStyle(
            fill: defaults.fill, stroke: defaults.stroke, strokeVisible: defaults.strokeVisible,
            opacity: defaults.opacity, blendMode: defaults.blendMode, shadow: defaults.shadow,
            shadowVisible: defaults.shadowVisible, fontName: defaults.fontName, fontSize: defaults.fontSize,
            alignment: defaults.alignment, hasText: false)
        let selected = selectedElements
        guard let first = selected.first else { return result }
        result.opacity = first.opacity
        result.blendMode = first.blendMode
        result.shadowVisible = first.shadow != nil
        if let shadow = first.shadow { result.shadow = shadow }

        var leaves: [Element] = []
        func collect(_ element: Element) {
            if let children = element.children { children.forEach(collect) } else { leaves.append(element) }
        }
        selected.forEach(collect)

        if let style = leaves.lazy.compactMap(\.style).first {
            result.fill = style.fill
            result.strokeVisible = style.stroke != nil
            if let stroke = style.stroke { result.stroke = stroke }
        }
        for leaf in leaves {
            switch leaf.content {
            case .text(let box, _):
                result.fontName = box.fontName
                result.fontSize = box.fontSize
                result.alignment = box.alignment
            case .textOnPath(_, let run, _):
                result.fontName = run.fontName
                result.fontSize = run.fontSize
            default:
                continue
            }
            result.hasText = true
            break
        }
        return result
    }

    func fillTransform(for element: Element, fill: Fill?) -> FillTransform? {
        if case .pattern = fill {
            // Tiles keep their place when one pattern is swapped for another,
            // and otherwise start at the shape's corner.
            if element.style?.fill?.pattern != nil, let existing = element.style?.fillTransform { return existing }
            guard let origin = Rect.union(element.contours.map(\.bounds))?.origin ?? geometry.bounds(of: element)?.origin
            else { return nil }
            return FillTransform(start: .zero, end: .zero, transform: .translation(origin))
        }
        guard let gradient = fill?.gradient else { return nil }
        let centered = gradient.kind == .radial
        if let existing = element.style?.fillTransform, element.style?.fill?.gradient?.kind == gradient.kind {
            return existing
        }
        guard let bounds = geometry.bounds(of: element) else { return nil }
        return .default(for: bounds, centered: centered)
    }

    /// On a hairline nobody could make out the tiles, so the first brush makes a line wide enough.
    private func brushWidth(_ stroke: LineStyle, taking brush: PathBrush?) -> Double {
        guard stroke.brush == nil, let brush, let tile = drawing.patterns[brush.pattern] ?? PatternTile.preset(brush.pattern)
        else { return stroke.width }
        return max(stroke.width, min(40, tile.size.height))
    }

    /// Applies to the selection and remembers the value for new objects.
    public func apply(_ change: StyleChange) {
        if shapeBuilder?.touched == true {
            finishShapeBuilder()
            beginShapeBuilder()
        }
        remember(change)
        guard !selection.isEmpty else {
            publishOverlay()
            return
        }
        cancelGesture()
        edit(change.name) {
            let used: PatternID? = switch change {
            case .fill(let fill): fill?.pattern?.pattern
            case .strokeBrush(let brush): brush?.pattern
            default: nil
            }
            if let used, drawing.patterns[used] == nil { drawing.patterns[used] = PatternTile.preset(used) }
            for element in selectedElements {
                // Work on a copy: placing gradients reads the drawing.
                var updated = element
                apply(change, to: &updated, isRoot: true)
                drawing.modify(element.id) { $0 = updated }
            }
        }
    }

    private func remember(_ change: StyleChange) {
        switch change {
        case .fill(let fill): defaults.fill = fill
        case .strokeVisible(let v): defaults.strokeVisible = v
        case .strokeColor(let c):
            defaults.stroke.color = c
            defaults.strokeVisible = true
        case .strokeWidth(let w):
            defaults.stroke.width = w
            defaults.strokeVisible = true
        case .strokeCap(let c): defaults.stroke.cap = c
        case .strokeJoin(let j): defaults.stroke.join = j
        case .dash(let d): defaults.stroke.dash = d
        case .startArrow(let a): defaults.stroke.startArrow = a
        case .endArrow(let a): defaults.stroke.endArrow = a
        case .strokeProfile(let p): defaults.stroke.profile = p
        case .strokeBrush(let b):
            defaults.stroke.width = brushWidth(defaults.stroke, taking: b)
            defaults.stroke.brush = b
            if b != nil { defaults.strokeVisible = true }
        case .opacity(let o): defaults.opacity = o
        case .blendMode(let b): defaults.blendMode = b
        case .shadowVisible(let v): defaults.shadowVisible = v
        case .shadowColor(let c): defaults.shadow.color = c
        case .shadowAngle(let a): defaults.shadow.angle = a
        case .shadowOffset(let o): defaults.shadow.offset = o
        case .shadowRadius(let r): defaults.shadow.radius = r
        case .fontName(let n): defaults.fontName = n
        case .fontSize(let s): defaults.fontSize = s
        case .textAlignment(let a): defaults.alignment = a
        }
    }

    private func apply(_ change: StyleChange, to element: inout Element, isRoot: Bool) {
        // Compositing properties belong to the selected object itself, paint
        // and type to everything inside it.
        switch change {
        case .opacity(let o):
            element.opacity = min(1, max(0, o))
            return
        case .blendMode(let mode):
            element.blendMode = mode
            return
        case .shadowVisible(let visible):
            element.shadow = visible ? (element.shadow ?? defaults.shadow) : nil
            return
        case .shadowColor, .shadowAngle, .shadowOffset, .shadowRadius:
            var shadow = element.shadow ?? defaults.shadow
            switch change {
            case .shadowColor(let c): shadow.color = c
            case .shadowAngle(let a): shadow.angle = a
            case .shadowOffset(let o): shadow.offset = max(0, o)
            case .shadowRadius(let r): shadow.radius = max(0, r)
            default: break
            }
            element.shadow = shadow
            return
        default:
            break
        }

        if var children = element.children {
            for i in children.indices { apply(change, to: &children[i], isRoot: false) }
            element.setChildren(children)
            return
        }

        switch (change, element.content) {
        case (.fontName(let n), .text(var box, let style)):
            box.fontName = n
            element.content = .text(box, style)
        case (.fontName(let n), .textOnPath(let p, var run, let style)):
            run.fontName = n
            element.content = .textOnPath(p, run, style)
        case (.fontSize(let s), .text(var box, let style)):
            box.fontSize = max(1, s)
            element.content = .text(box, style)
        case (.fontSize(let s), .textOnPath(let p, var run, let style)):
            run.fontSize = max(1, s)
            element.content = .textOnPath(p, run, style)
        case (.textAlignment(let a), .text(var box, let style)):
            box.alignment = a
            element.content = .text(box, style)
        default:
            break
        }

        guard var style = element.style else { return }
        var stroke = style.stroke ?? defaults.stroke
        switch change {
        case .fill(let fill):
            style.fillTransform = fillTransform(for: element, fill: fill)
            style.fill = fill
        case .strokeVisible(let visible):
            style.stroke = visible ? stroke : nil
        case .strokeColor(let c):
            stroke.color = c
            style.stroke = stroke
        case .strokeWidth(let w):
            stroke.width = max(0, w)
            style.stroke = stroke
        case .strokeCap(let c):
            stroke.cap = c
            style.stroke = stroke
        case .strokeJoin(let j):
            stroke.join = j
            style.stroke = stroke
        case .dash(let d):
            stroke.dash = d
            style.stroke = stroke
        case .startArrow(let a):
            stroke.startArrow = a
            style.stroke = stroke
        case .endArrow(let a):
            stroke.endArrow = a
            style.stroke = stroke
        case .strokeProfile(let profile):
            stroke.profile = profile
            style.stroke = stroke
        case .strokeBrush(let brush):
            stroke.width = brushWidth(stroke, taking: brush)
            stroke.brush = brush
            style.stroke = stroke
        default:
            return
        }
        element.style = style
    }
}
