import Foundation
import InkGeometry

public struct ElementID: Hashable, Sendable, Codable, Comparable {
    public var raw: UInt64
    public init(_ raw: UInt64) { self.raw = raw }
    public static func < (a: ElementID, b: ElementID) -> Bool { a.raw < b.raw }

    public init(from decoder: Decoder) throws {
        raw = try decoder.singleValueContainer().decode(UInt64.self)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(raw)
    }
}

public enum TextAlign: Int, Hashable, Sendable, Codable, CaseIterable {
    case left, center, right
}

/// A block of text wrapped to `width`. `transform` maps the box, whose origin is
/// its top-left corner, into the document. The height follows from layout.
public struct TextBox: Hashable, Sendable, Codable {
    public var text: String
    public var fontName: String
    public var fontSize: Double
    public var alignment: TextAlign
    public var width: Double
    public var transform: Transform

    public init(text: String, fontName: String = "Helvetica", fontSize: Double = 24, alignment: TextAlign = .left,
                width: Double, transform: Transform = .identity) {
        self.text = text
        self.fontName = fontName
        self.fontSize = fontSize
        self.alignment = alignment
        self.width = width
        self.transform = transform
    }

    public static let minimumWidth = 20.0
}

/// Text set along a path. `transform` carries scaling and rotation that was
/// applied to the object, so that glyphs follow it.
public struct TextRun: Hashable, Sendable, Codable {
    public var text: String
    public var fontName: String
    public var fontSize: Double
    /// Arc length before the first glyph.
    public var startOffset: Double
    public var transform: Transform

    public init(text: String, fontName: String = "Helvetica", fontSize: Double = 24, startOffset: Double = 0,
                transform: Transform = .identity) {
        self.text = text
        self.fontName = fontName
        self.fontSize = fontSize
        self.startOffset = startOffset
        self.transform = transform
    }
}

public struct Element: Identifiable, Hashable, Sendable, Codable {
    public indirect enum Content: Hashable, Sendable, Codable {
        case path(PathData, Style)
        case compoundPath([PathData], Style)
        case text(TextBox, Style)
        case textOnPath(PathData, TextRun, Style)
        /// `transform` maps the image's pixel rectangle into the document.
        case image(ImageID, Transform)
        case group([Element])
        /// Sources that are drawn once per transform of the replicator.
        case replica(Replicator, [Element])
    }

    private enum CodingKeys: String, CodingKey {
        case id, opacity, blendMode, shadow, content
        case boxedEffects = "effects"
    }

    public var id: ElementID
    public var opacity: Double
    public var blendMode: InkBlendMode
    public var shadow: DropShadow?
    /// Distortions applied when the element is drawn. Its content stays as it is.
    public var effects: EffectStack? {
        get { boxedEffects?.stack }
        set { boxedEffects = newValue.map(BoxedEffects.stack) }
    }
    private var boxedEffects: BoxedEffects?
    public var content: Content

    public init(id: ElementID = ElementID(0), content: Content, opacity: Double = 1,
                blendMode: InkBlendMode = .normal, shadow: DropShadow? = nil, effects: EffectStack? = nil) {
        self.id = id
        self.content = content
        self.opacity = opacity
        self.blendMode = blendMode
        self.shadow = shadow
        boxedEffects = effects.map(BoxedEffects.stack)
    }

    // MARK: Content access

    /// Style of a stylable element. Setting it on a group or image does nothing.
    public var style: Style? {
        get {
            switch content {
            case .path(_, let s), .compoundPath(_, let s), .text(_, let s), .textOnPath(_, _, let s): s
            case .image, .group, .replica: nil
            }
        }
        set {
            guard let newValue else { return }
            switch content {
            case .path(let p, _): content = .path(p, newValue)
            case .compoundPath(let p, _): content = .compoundPath(p, newValue)
            case .text(let t, _): content = .text(t, newValue)
            case .textOnPath(let p, let t, _): content = .textOnPath(p, t, newValue)
            case .image, .group, .replica: break
            }
        }
    }

    /// The contour of a single path or text-on-path element.
    public var path: PathData? {
        get {
            switch content {
            case .path(let p, _), .textOnPath(let p, _, _): p
            default: nil
            }
        }
        set {
            guard let newValue else { return }
            switch content {
            case .path(_, let s): content = .path(newValue, s)
            case .textOnPath(_, let t, let s): content = .textOnPath(newValue, t, s)
            default: break
            }
        }
    }

    /// Contours of a path, compound path or text-on-path element.
    public var contours: [PathData] {
        switch content {
        case .path(let p, _), .textOnPath(let p, _, _): [p]
        case .compoundPath(let p, _): p
        case .text, .image, .group, .replica: []
        }
    }

    /// What a group or a replica is made of.
    public var children: [Element]? {
        switch content {
        case .group(let c), .replica(_, let c): c
        default: nil
        }
    }

    /// Replaces the members of a group or the sources of a replica.
    public mutating func setChildren(_ children: [Element]) {
        switch content {
        case .group: content = .group(children)
        case .replica(let replicator, _): content = .replica(replicator, children)
        default: break
        }
    }

    public var isGroup: Bool {
        if case .group = content { return true }
        return false
    }

    public var replicator: Replicator? {
        get {
            if case .replica(let replicator, _) = content { return replicator }
            return nil
        }
        set {
            guard let newValue, case .replica(_, let children) = content else { return }
            content = .replica(newValue, children)
        }
    }

    /// The sources of a replica once for every copy, the source itself last so
    /// that it is on top. Members of the copies share their source's identifier.
    public var copies: [Element] {
        guard case .replica(let replicator, let sources) = content else { return [] }
        return replicator.transforms.reversed().flatMap { t in sources.map { $0.transformed(t) } }
    }

    public var hasEditableText: Bool {
        switch content {
        case .text, .textOnPath: true
        default: false
        }
    }

    /// Text of a text or text-on-path element.
    public var text: String? {
        get {
            switch content {
            case .text(let box, _): box.text
            case .textOnPath(_, let run, _): run.text
            default: nil
            }
        }
        set {
            guard let newValue else { return }
            switch content {
            case .text(var box, let s):
                box.text = newValue
                content = .text(box, s)
            case .textOnPath(let p, var run, let s):
                run.text = newValue
                content = .textOnPath(p, run, s)
            default: break
            }
        }
    }

    /// This element and everything nested in it, including mask contents.
    public func forEachDescendant(_ body: (Element) -> Void) {
        body(self)
        children?.forEach { $0.forEachDescendant(body) }
        style?.masked?.forEach { $0.forEachDescendant(body) }
    }

    // MARK: Transform

    public func transformed(_ t: Transform) -> Element {
        guard !t.isIdentity else { return self }
        var result = self
        if let frame = effects?.frame { result.effects?.frame = frame.concatenating(t) }
        switch content {
        case .path(let p, let s):
            result.content = .path(p.transformed(t), s.transformed(t))
        case .compoundPath(let p, let s):
            result.content = .compoundPath(p.map { $0.transformed(t) }, s.transformed(t))
        case .text(var box, let s):
            box.transform = box.transform.concatenating(t)
            result.content = .text(box, s.transformed(t))
        case .textOnPath(let p, var run, let s):
            run.transform = run.transform.concatenating(t)
            result.content = .textOnPath(p.transformed(t), run, s.transformed(t))
        case .image(let image, let existing):
            result.content = .image(image, existing.concatenating(t))
        case .group(let children):
            result.content = .group(children.map { $0.transformed(t) })
        case .replica(var replicator, let children):
            replicator.frame = replicator.frame.concatenating(t)
            result.content = .replica(replicator, children.map { $0.transformed(t) })
        }
        return result
    }

    /// The element grown evenly by `t` with its lines and shadows, which `transformed` leaves as they are.
    public func scaled(_ t: Transform) -> Element {
        transformed(t).withLines(scaledBy: abs(t.determinant).squareRoot())
    }

    private func withLines(scaledBy factor: Double) -> Element {
        var result = self
        if let shadow {
            result.shadow?.offset = shadow.offset * factor
            result.shadow?.radius = shadow.radius * factor
        }
        if let children {
            result.setChildren(children.map { $0.withLines(scaledBy: factor) })
        } else if var style {
            if let stroke = style.stroke {
                style.stroke?.width = stroke.width * factor
                style.stroke?.dash = stroke.dash.map { $0 * factor }
            }
            style.masked = style.masked?.map { $0.withLines(scaledBy: factor) }
            result.style = style
        }
        return result
    }

    // MARK: Colour

    /// Which parts of an element a colour adjustment touches.
    public struct ColorScope: OptionSet, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let stroke = ColorScope(rawValue: 1)
        public static let fill = ColorScope(rawValue: 2)
        public static let shadow = ColorScope(rawValue: 4)
        public static let all: ColorScope = [.stroke, .fill, .shadow]
    }

    public func adjustingColors(scope: ColorScope, _ transform: (InkColor) -> InkColor) -> Element {
        var result = self
        if scope.contains(.shadow), let shadow = result.shadow {
            result.shadow?.color = transform(shadow.color)
        }
        if var style = result.style {
            if scope.contains(.fill) { style.fill = style.fill?.mapColors(transform) }
            if scope.contains(.stroke), let stroke = style.stroke { style.stroke?.color = transform(stroke.color) }
            style.masked = style.masked?.map { $0.adjustingColors(scope: scope, transform) }
            result.style = style
        }
        if let children = result.children {
            result.setChildren(children.map { $0.adjustingColors(scope: scope, transform) })
        }
        return result
    }
}

/// Keeps the stack out of line. Elements are copied at every level when groups
/// are walked, and a larger element runs small thread stacks out of space.
private indirect enum BoxedEffects: Hashable, Sendable, Codable {
    case stack(EffectStack)

    var stack: EffectStack {
        switch self {
        case .stack(let stack): stack
        }
    }

    init(from decoder: Decoder) throws { self = .stack(try EffectStack(from: decoder)) }
    func encode(to encoder: Encoder) throws { try stack.encode(to: encoder) }
}

extension Style {
    /// Gradient placement and mask contents move with their object. Stroke widths
    /// and shadows deliberately do not scale.
    func transformed(_ t: Transform) -> Style {
        var result = self
        result.fillTransform = fillTransform?.applying(t)
        result.masked = masked?.map { $0.transformed(t) }
        // In a mirror, left becomes right.
        if t.determinant < 0, let stroke {
            result.stroke?.profile = stroke.profile?.mirrored
            result.stroke?.brush?.flips.toggle()
        }
        return result
    }
}
