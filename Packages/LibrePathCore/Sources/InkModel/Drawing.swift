import Foundation
import InkGeometry

public struct LayerID: Hashable, Sendable, Codable {
    public var raw: UInt64
    public init(_ raw: UInt64) { self.raw = raw }

    public init(from decoder: Decoder) throws {
        raw = try decoder.singleValueContainer().decode(UInt64.self)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(raw)
    }
}

/// Content hash of an image's encoded bytes.
public struct ImageID: Hashable, Sendable, Codable {
    public var sha256: String
    public init(sha256: String) { self.sha256 = sha256 }
    public init(hashing data: Data) { sha256 = SHA256.hexDigest(of: data) }

    public init(from decoder: Decoder) throws {
        sha256 = try decoder.singleValueContainer().decode(String.self)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(sha256)
    }
}

/// An encoded image and its pixel size. The bytes are stored once per drawing.
public struct ImageAsset: Hashable, Sendable {
    public var data: Data
    public var pixelSize: Size2
    public var mimeType: String

    public init(data: Data, pixelSize: Size2, mimeType: String) {
        self.data = data
        self.pixelSize = pixelSize
        self.mimeType = mimeType
    }

    public var naturalBounds: Rect { Rect(origin: .zero, size: pixelSize) }
}

public enum DocumentUnit: String, Hashable, Sendable, Codable, CaseIterable {
    case points = "Points"
    case picas = "Picas"
    case inches = "Inches"
    case millimeters = "Millimeters"
    case centimeters = "Centimeters"
    case pixels = "Pixels"

    public var pointsPerUnit: Double {
        switch self {
        case .points, .pixels: 1
        case .picas: 12
        case .inches: 72
        case .millimeters: 2.835
        case .centimeters: 28.35
        }
    }

    public var abbreviation: String {
        switch self {
        case .points: "pt"
        case .picas: "pc"
        case .inches: "in"
        case .millimeters: "mm"
        case .centimeters: "cm"
        case .pixels: "px"
        }
    }
}

/// A line across the page to line things up with.
public struct RulerGuide: Hashable, Sendable, Codable {
    public enum Axis: String, Hashable, Sendable, Codable {
        /// Up and down, at a distance from the left edge.
        case vertical
        /// From side to side, at a distance from the top edge.
        case horizontal

        public func position(of point: Vec2) -> Double { self == .vertical ? point.x : point.y }
    }

    public var axis: Axis
    public var position: Double

    public init(_ axis: Axis, at position: Double) {
        self.axis = axis
        self.position = position
    }
}

public struct DrawingSettings: Hashable, Sendable, Codable {
    public var units: DocumentUnit
    public var snapToPoints: Bool
    public var snapToEdges: Bool
    public var snapToGrid: Bool
    public var dynamicGuides: Bool
    public var showGrid: Bool
    public var gridSpacing: Double
    public var isolateActiveLayer: Bool
    public var outlineMode: Bool
    public var rulersVisible: Bool
    /// Optional, like the next one, so that older files still open.
    public var guides: [RulerGuide]?
    public var guidesHidden: Bool?
    /// Set on a drawing just created, until its page has been chosen. It is
    /// saved with the file, because a new document may be reopened from disk
    /// before it is first shown.
    public var awaitsSetup: Bool?

    public init(units: DocumentUnit = .points, snapToPoints: Bool = false, snapToEdges: Bool = false,
                snapToGrid: Bool = false, dynamicGuides: Bool = false, showGrid: Bool = false,
                gridSpacing: Double = 36, isolateActiveLayer: Bool = false, outlineMode: Bool = false,
                rulersVisible: Bool = false) {
        self.units = units
        self.snapToPoints = snapToPoints
        self.snapToEdges = snapToEdges
        self.snapToGrid = snapToGrid
        self.dynamicGuides = dynamicGuides
        self.showGrid = showGrid
        self.gridSpacing = gridSpacing
        self.isolateActiveLayer = isolateActiveLayer
        self.outlineMode = outlineMode
        self.rulersVisible = rulersVisible
    }

    public var showsGuides: Bool {
        get { guidesHidden != true }
        set { guidesHidden = newValue ? nil : true }
    }
}

public struct InkLayer: Identifiable, Hashable, Sendable, Codable {
    public var id: LayerID
    public var name: String
    public var visible: Bool
    public var locked: Bool
    public var opacity: Double
    /// How the layer as a whole mixes with the layers below it.
    public var blendMode: InkBlendMode
    public var highlightColor: InkColor
    /// Set on the passing layer that holds a pattern's tile while it is edited.
    /// Such a layer is never saved.
    public var editsPattern: PatternID?
    /// Back to front.
    public var elements: [Element]

    public init(id: LayerID, name: String, visible: Bool = true, locked: Bool = false, opacity: Double = 1,
                blendMode: InkBlendMode = .normal, highlightColor: InkColor = InkColor(red: 0.1, green: 0.5, blue: 1), elements: [Element] = []) {
        self.id = id
        self.name = name
        self.visible = visible
        self.locked = locked
        self.opacity = opacity
        self.blendMode = blendMode
        self.highlightColor = highlightColor
        self.elements = elements
    }

    public var isEditable: Bool { visible && !locked }
}

public struct Drawing: Hashable, Sendable {
    public static let minimumDimension = 16.0
    public static let maximumDimension = 16000.0

    public var size: Size2
    public var settings: DrawingSettings
    /// Back to front. Never empty.
    public var layers: [InkLayer]
    public var activeLayerID: LayerID
    public var images: [ImageID: ImageAsset]
    /// Tiles that pattern fills refer to, whether or not anything uses them.
    public var patterns: [PatternID: PatternTile] = [:]
    /// Highest identifier handed out so far.
    public private(set) var lastID: UInt64

    public init(size: Size2, settings: DrawingSettings = DrawingSettings()) {
        self.size = size
        self.settings = settings
        layers = [InkLayer(id: LayerID(1), name: "Layer 1", highlightColor: Drawing.highlightColor(at: 0))]
        activeLayerID = LayerID(1)
        images = [:]
        lastID = 1
    }

    /// Builds a drawing from already constructed layers, assigning fresh
    /// identifiers to every layer and element.
    public init(size: Size2, settings: DrawingSettings, layers: [InkLayer], activeLayerIndex: Int,
                images: [ImageID: ImageAsset]) {
        self.size = size
        self.settings = settings
        self.images = images
        self.layers = []
        lastID = 0
        activeLayerID = LayerID(0)
        for var layer in layers {
            layer.id = makeLayerID()
            layer.elements = layer.elements.map { assigningNewIDs(to: $0) }
            self.layers.append(layer)
        }
        if self.layers.isEmpty {
            self.layers = [InkLayer(id: makeLayerID(), name: "Layer 1", highlightColor: Drawing.highlightColor(at: 0))]
        }
        activeLayerID = self.layers[self.layers.indices.contains(activeLayerIndex) ? activeLayerIndex : self.layers.count - 1].id
    }

    public var bounds: Rect { Rect(origin: .zero, size: size) }

    /// The layers that show and can be touched: all of them, or only the
    /// passing one while a pattern is edited.
    public var workingLayers: [InkLayer] {
        layers.last { $0.editsPattern != nil }.map { [$0] } ?? layers
    }

    /// The drawing without the passing layer of a pattern being edited.
    public var finished: Drawing {
        guard layers.contains(where: { $0.editsPattern != nil }) else { return self }
        var result = self
        result.layers.removeAll { $0.editsPattern != nil }
        if result.layerIndex(activeLayerID) == nil, let last = result.layers.last { result.activeLayerID = last.id }
        return result
    }

    public mutating func makeElementID() -> ElementID {
        lastID += 1
        return ElementID(lastID)
    }

    public mutating func makeLayerID() -> LayerID {
        lastID += 1
        return LayerID(lastID)
    }

    /// A copy of `element` in which it and all nested elements have new identifiers.
    public mutating func assigningNewIDs(to element: Element) -> Element {
        var result = element
        result.id = makeElementID()
        // Groups nest deeply, so the way down is kept free of large frames.
        if let children = element.children { replaceChildren(of: &result, with: newIDs(children)) }
        if let masked = Self.masked(of: element) { replaceMasked(of: &result, with: newIDs(masked)) }
        return result
    }

    private mutating func newIDs(_ elements: [Element]) -> [Element] {
        var result = elements
        for i in result.indices { renew(&result[i]) }
        return result
    }

    @inline(never) private mutating func renew(_ element: inout Element) { element = assigningNewIDs(to: element) }

    @inline(never) private func replaceChildren(of element: inout Element, with children: [Element]) {
        element.setChildren(children)
    }

    @inline(never) private static func masked(of element: Element) -> [Element]? { element.style?.masked }

    @inline(never) private func replaceMasked(of element: inout Element, with masked: [Element]) {
        element.style?.masked = masked
    }

    public static func highlightColor(at index: Int) -> InkColor {
        InkColor(hue: (0.58 + Double(index) * 0.381966).truncatingRemainder(dividingBy: 1), saturation: 0.75, brightness: 0.95)
    }

    // MARK: Layers

    public var activeLayerIndex: Int {
        layers.firstIndex { $0.id == activeLayerID } ?? layers.count - 1
    }

    public var activeLayer: InkLayer {
        get { layers[activeLayerIndex] }
        set { layers[activeLayerIndex] = newValue }
    }

    public func layerIndex(_ id: LayerID) -> Int? { layers.firstIndex { $0.id == id } }

    public func uniqueLayerName() -> String {
        let used = Set(layers.map(\.name))
        var n = layers.count + 1
        while used.contains("Layer \(n)") { n += 1 }
        return "Layer \(n)"
    }

    // MARK: Elements

    /// Position of a top-level element.
    public struct Position: Hashable, Sendable {
        public var layer: Int
        public var index: Int
        public init(layer: Int, index: Int) {
            self.layer = layer
            self.index = index
        }
    }

    public func position(of id: ElementID) -> Position? {
        for (l, layer) in layers.enumerated() {
            if let i = layer.elements.firstIndex(where: { $0.id == id }) { return Position(layer: l, index: i) }
        }
        return nil
    }

    /// Positions of many top-level elements in one pass.
    public func positions(of ids: Set<ElementID>) -> [ElementID: Position] {
        var result: [ElementID: Position] = [:]
        result.reserveCapacity(ids.count)
        for (l, layer) in layers.enumerated() {
            for (i, element) in layer.elements.enumerated() where ids.contains(element.id) {
                result[element.id] = Position(layer: l, index: i)
            }
        }
        return result
    }

    public subscript(position: Position) -> Element {
        get { layers[position.layer].elements[position.index] }
        set { layers[position.layer].elements[position.index] = newValue }
    }

    public func element(_ id: ElementID) -> Element? {
        position(of: id).map { self[$0] }
    }

    /// Replaces the top-level element with the same identifier.
    public mutating func update(_ element: Element) {
        if let p = position(of: element.id) { self[p] = element }
    }

    /// Selected elements in paint order.
    public func elements(withIDs ids: Set<ElementID>) -> [Element] {
        var result: [Element] = []
        for layer in layers {
            for element in layer.elements where ids.contains(element.id) { result.append(element) }
        }
        return result
    }

    public var allElements: [Element] { layers.flatMap(\.elements) }

    @discardableResult
    public mutating func append(_ element: Element) -> ElementID {
        let added = assigningNewIDs(to: element)
        layers[activeLayerIndex].elements.append(added)
        return added.id
    }

    public mutating func removeElements(_ ids: Set<ElementID>) {
        guard !ids.isEmpty else { return }
        for i in layers.indices where layers[i].elements.contains(where: { ids.contains($0.id) }) {
            layers[i].elements.removeAll { ids.contains($0.id) }
        }
    }

    // MARK: Images

    /// Stores image bytes once and returns their identifier.
    public mutating func addImage(_ asset: ImageAsset) -> ImageID {
        let id = ImageID(hashing: asset.data)
        images[id] = asset
        return id
    }

    /// Image identifiers still referenced by some element.
    public var referencedImageIDs: Set<ImageID> {
        var result: Set<ImageID> = []
        for element in allElements + patterns.values.flatMap(\.elements) {
            element.forEachDescendant {
                if case .image(let id, _) = $0.content { result.insert(id) }
            }
        }
        return result
    }

    public mutating func purgeUnusedImages() {
        let used = referencedImageIDs
        images = images.filter { used.contains($0.key) }
    }
}
