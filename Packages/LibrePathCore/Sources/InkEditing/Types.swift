import Foundation
import InkGeometry
import InkModel

public enum ToolKind: String, CaseIterable, Sendable, Identifiable {
    /// Dragging empty canvas draws a rectangle, a lasso or a line.
    case select, lassoSelect, lineSelect
    /// Picks anchors, as many as wanted, from any path.
    case directSelect
    case pen, addAnchor, scissors
    case freehand, closedFreehand, eraser
    /// Makes a stroke wider or narrower at any place along it.
    case width
    case rectangle, oval, star, polygon, line, spiral
    case text, eyedropper
    /// Colours the area enclosed where it is tapped.
    case areaFill
    case scale, rotate
    case mirror, repeating
    /// Bends whole objects while they stay editable.
    case warp
    /// Joins and removes the areas that overlapping shapes make.
    case shapeBuilder

    public var id: String { rawValue }

    public var isShape: Bool {
        switch self {
        case .rectangle, .oval, .star, .polygon, .line, .spiral: true
        default: false
        }
    }

    public var isSelection: Bool {
        selectsObjects || self == .directSelect
    }

    /// The pointers that take whole objects, never their anchors.
    public var selectsObjects: Bool {
        switch self {
        case .select, .lassoSelect, .lineSelect: true
        default: false
        }
    }
}

public struct ToolOptions: Hashable, Sendable {
    public var cornerRadius = 0.0
    public var polygonSides = 5
    public var starPoints = 5
    public var starInnerRatio = 0.5
    /// Percentage of radius kept per quarter turn.
    public var spiralDecay = 80.0
    /// Screen points.
    public var eraserSize = 20.0
    /// Screen points of deviation allowed when smoothing freehand strokes.
    public var smoothing = 5.0
    /// What the width of freehand lines follows.
    public var widthSource = StrokeWidthSource.pressure
    /// The share of the full width where a line is thinnest.
    public var thinEnd = 0.2

    public init() {}
}

/// Attributes given to newly created objects.
public struct StyleDefaults: Hashable, Sendable {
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

    public init() {
        fill = .color(.white)
        stroke = LineStyle(width: 1, cap: .butt, join: .round, color: .black)
        strokeVisible = true
        opacity = 1
        blendMode = .normal
        shadow = DropShadow()
        shadowVisible = false
        fontName = "Helvetica"
        fontSize = 24
        alignment = .left
    }

    public var activeStroke: LineStyle? { strokeVisible ? stroke : nil }
    public var activeShadow: DropShadow? { shadowVisible ? shadow : nil }
}

public struct PointerModifiers: OptionSet, Sendable, Hashable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let shift = PointerModifiers(rawValue: 1)
    public static let option = PointerModifiers(rawValue: 2)
    public static let control = PointerModifiers(rawValue: 4)
    /// A finger resting on the screen while another one, or the pencil, draws.
    public static let secondaryTouch = PointerModifiers(rawValue: 8)

    public var constrains: Bool { contains(.shift) || contains(.secondaryTouch) }
    public var alternate: Bool { contains(.option) || contains(.secondaryTouch) }
}

public enum PointerDevice: Sendable, Hashable { case touch, pencil, mouse }

public enum PointerPhase: Sendable, Hashable { case began, moved, ended, cancelled }

public struct PointerEvent: Sendable, Hashable {
    /// Document coordinates, before snapping.
    public var location: Vec2
    public var tapCount: Int
    public var modifiers: PointerModifiers
    public var pressure: Double
    public var device: PointerDevice
    /// Seconds on any clock.
    public var time: Double
    /// Names a pressure that is only a guess until `Editor.refinePressure` brings the real one.
    public var estimate: Int?

    public init(_ location: Vec2, tapCount: Int = 1, modifiers: PointerModifiers = [], pressure: Double = 1,
                device: PointerDevice = .mouse, time: Double = 0, estimate: Int? = nil) {
        self.location = location
        self.tapCount = tapCount
        self.modifiers = modifiers
        self.pressure = pressure
        self.device = device
        self.time = time
        self.estimate = estimate
    }
}

/// One anchor of one contour of one element.
public struct NodeRef: Hashable, Sendable {
    public var element: ElementID
    public var contour: Int
    public var node: Int

    public init(element: ElementID, contour: Int = 0, node: Int) {
        self.element = element
        self.contour = contour
        self.node = node
    }
}

public struct Selection: Hashable, Sendable {
    /// May name elements nested inside groups.
    public var elements: Set<ElementID>
    public var nodes: Set<NodeRef>

    public init(elements: Set<ElementID> = [], nodes: Set<NodeRef> = []) {
        self.elements = elements
        self.nodes = nodes
    }

    public var isEmpty: Bool { elements.isEmpty }
    public var count: Int { elements.count }

    public func contains(_ id: ElementID) -> Bool { elements.contains(id) }

    public mutating func clear() {
        elements = []
        nodes = []
    }
}

/// What changed, so that views only redo the necessary work.
public struct ChangeSet: Equatable, Sendable {
    /// Area of the document whose appearance changed.
    public var dirty: Rect?
    /// Everything must be redrawn.
    public var redrawAll = false
    public var documentChanged = false
    public var selectionChanged = false
    public var layersChanged = false
    public var settingsChanged = false
    /// Settings that controls show but the document does not hold.
    public var toolStateChanged = false

    public init() {}
    public var isEmpty: Bool { self == ChangeSet() }

    public mutating func formUnion(_ other: ChangeSet) {
        dirty = Rect.union(dirty, other.dirty)
        redrawAll = redrawAll || other.redrawAll
        documentChanged = documentChanged || other.documentChanged
        selectionChanged = selectionChanged || other.selectionChanged
        layersChanged = layersChanged || other.layersChanged
        settingsChanged = settingsChanged || other.settingsChanged
        toolStateChanged = toolStateChanged || other.toolStateChanged
    }
}

/// Uncommitted appearance during a drag. The model is untouched until release.
public struct Preview: Equatable, Sendable {
    /// Keyed by top-level element.
    public var replacements: [ElementID: Element] = [:]
    public var additions: [Element] = []
    /// Set when every replacement is the original moved by this much, so a view
    /// can slide one cached picture instead of redrawing.
    public var offset: Vec2?
    /// The same for a resize or turn: every replacement is the original
    /// transformed by this.
    public var transform: Transform?

    public init() {}
    public var isEmpty: Bool { replacements.isEmpty && additions.isEmpty }
}

/// Editing chrome, in document coordinates. Sizes are chosen by the view.
public enum OverlayPrimitive: Equatable, Sendable {
    case outline(PathData, InkColor)
    /// The contours of an object as it holds them, moved as one. A view can
    /// keep them built and only change where they are.
    case outlines([PathData], InkColor, Transform?)
    case quad([Vec2], InkColor)
    case anchor(Vec2, selected: Bool, InkColor)
    /// Points that are only shown, as of shapes not made yet. A view leaves them out
    /// where so many are in sight that they would hide what they mark.
    case points([Vec2], InkColor)
    case controlHandle(Vec2, from: Vec2, InkColor)
    case marquee(Rect)
    /// A selection stroke; closed when it is a lasso.
    case lasso([Vec2], closed: Bool)
    case guide(Vec2, Vec2)
    case pivot(Vec2)
    case gradientAxis(Vec2, Vec2)
    case gradientHandle(Vec2, InkColor)
    case textHandle(Vec2, InkColor)
    /// A line across the whole view.
    case rulerGuide(RulerGuide, active: Bool)
    /// A mirror line.
    case axis(Vec2, Vec2)
    /// The large grip that places an axis or centre.
    case puck(Vec2)
    /// A small grip that turns, stretches or spaces something.
    case knob(Vec2)
    /// A corner or side of the box around the selection.
    case grip(Vec2)
    /// Brush footprint while erasing; `width` is in document units.
    case brush([Vec2], width: Double)
    /// A value next to the grip being dragged.
    case label(Vec2, EffectHandle, String)
    /// Words next to the pointer.
    case note(Vec2, String)
    /// One area of overlapping shapes.
    case region([PathData], RegionState)
    /// The colour the eyedropper would take from under the pointer.
    case sample(Vec2, InkColor)
}

/// Requests the editor cannot fulfil without a user interface.
public enum EditorRequest: Equatable, Sendable {
    case editText(ElementID)
    case pickedStyle
    /// Something was to be drawn while the active layer is locked or hidden.
    case explainBlockedLayer
    /// An area was to be filled where no lines close one off.
    case explainNoArea
    /// There is more in the selection than can be worked on at once.
    case explainTooComplex
    /// The pointer reached something new; a soft tick can say so.
    case tick
}

extension ToolKind {
    /// Adds a new object with every use. Text also edits, so it is not here.
    var draws: Bool {
        switch self {
        case .pen, .freehand, .closedFreehand, .rectangle, .oval, .star, .polygon, .line, .spiral, .areaFill: true
        default: false
        }
    }
}
