import Foundation
import InkGeometry
import InkModel

public struct SVGImportResult: Sendable {
    public var drawing: Drawing
    /// The JPEG stored by LibrePath in the file's metadata.
    public var thumbnail: Data?
    /// Things that were skipped or approximated.
    public var warnings: [String]
}

/// Reads SVG into a drawing, following the legacy Inkpad importer for units,
/// layers and masks.
public struct SVGImporter: Sendable {
    /// Used to place text by its baseline and to measure its width.
    public var textEngine: any TextLayoutEngine

    public init(textEngine: any TextLayoutEngine) {
        self.textEngine = textEngine
    }

    public func importDrawing(from data: Data) throws -> SVGImportResult {
        let document = try SVGDocument(data: data)
        var converter = SVGConverter(document: document, textEngine: textEngine)
        let drawing = try converter.drawing()
        let thumbnail = document.thumbnail.flatMap { SVGConverter.dataURI($0)?.data }
        return SVGImportResult(drawing: drawing, thumbnail: thumbnail, warnings: converter.warnings)
    }
}

/// What a node inherits from its ancestors.
struct SVGContext {
    /// Maps the current user space into the document.
    var transform = Transform.identity
    var style: [String: String] = [:]
    var viewport = Size2(1000, 1000)
    var depth = 0
    /// Inside a clip path, where `clip-rule` decides the fill rule.
    var clipping = false

    var diagonal: Double { ((viewport.width * viewport.width + viewport.height * viewport.height) / 2).squareRoot() }

    /// How much the current transform magnifies lengths.
    var scale: Double { SVGContext.scale(of: transform) }

    static func scale(of t: Transform) -> Double {
        let s = abs(t.determinant).squareRoot()
        return s.isFinite ? s : 1
    }
}

struct SVGEffects {
    var opacity = 1.0
    var blend = InkBlendMode.normal
    var shadow: DropShadow?
}

struct SVGConverter {
    static let maximumDepth = 64
    static let maximumVisits = 400_000
    static let maximumPathNodes = 2_000_000
    static let maximumRereadBytes = 32_000_000
    static let maximumLaidOutBytes = 2_000_000

    let document: SVGDocument
    let textEngine: any TextLayoutEngine
    var warnings: [String] = []
    var images: [ImageID: ImageAsset] = [:]

    private var active: Set<ObjectIdentifier> = []
    private var visits = 0
    private var pathNodes = 0
    private var reread = 0
    private var laidOut = 0
    private var converted: Set<ObjectIdentifier> = []
    private var pathCache: [ObjectIdentifier: [PathData]] = [:]
    var imageCache: [ObjectIdentifier: ImageID?] = [:]
    var gradientCache: [ObjectIdentifier: SVGGradient?] = [:]
    var patterns: [PatternID: PatternTile] = [:]
    /// Which tile each pattern node or tile group became.
    private var tileCache: [ObjectIdentifier: PatternID] = [:]

    init(document: SVGDocument, textEngine: any TextLayoutEngine) {
        self.document = document
        self.textEngine = textEngine
    }

    mutating func warn(_ message: String) {
        if warnings.count < 100, warnings.last != message { warnings.append(message) }
    }

    private static let inheritable = [
        "fill", "fill-opacity", "fill-rule", "clip-rule", "stroke", "stroke-width", "stroke-linecap",
        "stroke-linejoin", "stroke-opacity", "stroke-dasharray", "font-family", "font-size", "text-anchor",
        "visibility", "color", "xml:space",
    ]

    /// The context `node` establishes, or nil if its transform is unusable.
    func context(for node: SVGNode, in parent: SVGContext) -> SVGContext? {
        var context = parent
        context.depth += 1
        for key in Self.inheritable {
            if let value = node[key], value != "inherit" { context.style[key] = value }
        }
        if let transform = node["transform"] {
            context.transform = SVGTransformParser.parse(transform).concatenating(parent.transform)
            guard SVGTransformParser.isFinite(context.transform) else { return nil }
        }
        return context
    }

    // MARK: Document

    mutating func drawing() throws -> Drawing {
        let root = document.root
        var context = SVGContext()
        guard let rootContext = self.context(for: root, in: context) else { throw SVGImportError.notSVG }
        context = rootContext

        let width = root["width"].flatMap { SVGValues.length($0, relativeTo: context.viewport.width) } ?? 0
        let height = root["height"].flatMap { SVGValues.length($0, relativeTo: context.viewport.height) } ?? 0
        let sized = width > 0 && height > 0
        if sized { context.viewport = Size2(width, height) }
        applyViewBox(of: root, to: &context)

        var (layers, active) = try layers(of: root, in: context)
        if layers.isEmpty {
            layers = [InkLayer(id: LayerID(0), name: "Layer 1", highlightColor: Drawing.highlightColor(at: 0))]
        }

        var size = Size2(width, height)
        if !sized {
            let geometry = ElementGeometry(images: images, textEngine: textEngine)
            let bounds = Rect.union(layers.flatMap(\.elements).map { geometry.styleBounds(of: $0) })
            size = Size2(max(width, bounds?.maxX ?? context.viewport.width),
                         max(height, bounds?.maxY ?? context.viewport.height))
        }
        func clamped(_ v: Double) -> Double {
            v.isFinite ? min(Drawing.maximumDimension, max(Drawing.minimumDimension, v)) : Drawing.minimumDimension
        }
        var result = Drawing(size: Size2(clamped(size.width), clamped(size.height)), settings: settings(),
                             layers: layers, activeLayerIndex: active ?? layers.count - 1,
                             images: images)
        result.patterns = ModelSanitizer.acyclic(patterns)
        return result
    }

    private func settings() -> DrawingSettings {
        var result = DrawingSettings()
        for (key, value) in document.settings {
            let flag = ["1", "true", "yes"].contains(value.lowercased())
            switch key {
            case "Units": result.units = DocumentUnit(rawValue: value) ?? result.units
            case "GridSpacing":
                if let spacing = Double(value), spacing.isFinite, spacing > 0, spacing <= 1e6 { result.gridSpacing = spacing }
            case "ShowGrid": result.showGrid = flag
            case "SnapToGrid": result.snapToGrid = flag
            case "SnapToPoints": result.snapToPoints = flag
            case "SnapToEdges": result.snapToEdges = flag
            case "DynamicGuides": result.dynamicGuides = flag
            case "RulersVisible": result.rulersVisible = flag
            case "IsolateActiveLayer": result.isolateActiveLayer = flag
            case "OutlineMode": result.outlineMode = flag
            case "Guides":
                let guides = value.split(separator: " ").compactMap { word -> RulerGuide? in
                    guard let axis: RulerGuide.Axis = word.first == "v" ? .vertical : word.first == "h" ? .horizontal : nil,
                          let position = Double(word.dropFirst()) else { return nil }
                    return RulerGuide(axis, at: position)
                }
                result.guides = ModelSanitizer.guides(guides)
            case "GuidesHidden": result.showsGuides = !flag
            default: break
            }
        }
        return result
    }

    /// A group directly under the root that has a name or identifier.
    private func isLayer(_ node: SVGNode) -> Bool {
        guard node.name == "g", node["inkpad:layerName"] != nil || node["id"] != nil else { return false }
        // A group that blends is artwork, unless it says it is a layer.
        let blending = node["inkpad:layerName"] == nil ? ["inkpad:blendMode", "mix-blend-mode"] : []
        return (["inkpad:mask", "inkpad:d", "inkpad:group", "clip-path", "inkpad:shadowColor"] + blending)
            .allSatisfy { node[$0] == nil }
    }

    private func layerName(_ node: SVGNode) -> String {
        node["inkpad:layerName"] ?? node["id"] ?? "Untitled"
    }

    private mutating func layers(of root: SVGNode, in context: SVGContext) throws -> (layers: [InkLayer], active: Int?) {
        var layers: [InkLayer] = []
        var active: Int?
        var loose: [Element] = []
        func makeLayer(_ name: String, _ elements: [Element]) -> InkLayer {
            InkLayer(id: LayerID(0), name: name, highlightColor: Drawing.highlightColor(at: layers.count), elements: elements)
        }
        func flush() {
            guard !loose.isEmpty else { return }
            layers.append(makeLayer("Untitled", loose))
            loose = []
        }

        for node in root.children {
            guard isLayer(node), var inner = self.context(for: node, in: context) else {
                loose += try convert(node, in: context)
                continue
            }
            // Layer visibility is a property of the layer, not of its elements.
            inner.style["visibility"] = context.style["visibility"]
            var elements: [Element] = []
            for child in node.children { elements += try convert(child, in: inner) }
            // An identifier alone does not make an empty group worth keeping.
            guard !elements.isEmpty || node["inkpad:layerName"] != nil else { continue }
            flush()
            var layer = makeLayer(layerName(node), elements)
            layer.visible = node["visibility"] != "hidden" && node["display"] != "none"
            layer.locked = node["inkpad:locked"] == "true"
            layer.opacity = opacity(node["opacity"])
            layer.blendMode = node["inkpad:blendMode"].flatMap { InkBlendMode(inkpadName: $0) }
                ?? node["mix-blend-mode"].flatMap { InkBlendMode(svgName: $0) } ?? .normal
            if let color = node["inkpad:highlightColor"].flatMap(SVGValues.color) { layer.highlightColor = color }
            if node["inkpad:active"] == "true" { active = layers.count }
            layers.append(layer)
        }
        flush()
        return (layers, active)
    }

    // MARK: Viewports

    /// Maps a box of `content` size at the content origin into `box`.
    static func aspectTransform(_ preserve: String?, content: Rect, box: Rect) -> Transform {
        let tokens = (preserve ?? "").lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        var scaleX = box.width / content.width
        var scaleY = box.height / content.height
        var offset = Vec2.zero
        if !tokens.contains("none") {
            let slice = tokens.contains("slice")
            let uniform = slice ? max(scaleX, scaleY) : min(scaleX, scaleY)
            let align = tokens.first { $0.hasPrefix("x") } ?? "xmidymid"
            func fraction(_ axis: String) -> Double {
                align.contains(axis + "min") ? 0 : align.contains(axis + "max") ? 1 : 0.5
            }
            offset = Vec2((box.width - content.width * uniform) * fraction("x"),
                          (box.height - content.height * uniform) * fraction("y"))
            scaleX = uniform
            scaleY = uniform
        }
        return Transform.translation(-content.minX, -content.minY)
            .concatenating(.scale(scaleX, scaleY))
            .concatenating(.translation(box.origin + offset))
    }

    /// Applies `node`'s viewBox, fitting it into the current viewport.
    func applyViewBox(of node: SVGNode, to context: inout SVGContext) {
        guard let viewBox = node["viewBox"] else { return }
        let v = SVGScanner.numbers(in: viewBox)
        guard v.count == 4, v[2] > 0, v[3] > 0 else { return }
        let fit = Self.aspectTransform(node["preserveAspectRatio"], content: Rect(x: v[0], y: v[1], width: v[2], height: v[3]),
                                       box: Rect(origin: .zero, size: context.viewport))
        let combined = fit.concatenating(context.transform)
        guard SVGTransformParser.isFinite(combined) else { return }
        context.transform = combined
        context.viewport = Size2(v[2], v[3])
    }

    // MARK: Traversal

    /// Elements that `node` draws.
    ///
    /// The functions on the recursive path are kept small: documents can nest
    /// deeply and imports may run on threads with small stacks.
    mutating func convert(_ node: SVGNode, in parent: SVGContext) throws -> [Element] {
        guard let context = self.context(for: node, in: parent) else { return [] }
        try enter(node, depth: context.depth)
        defer { leave(node) }

        switch node.name {
        case "g":
            if node["inkpad:replica"] != nil { return try clipped(replica(node, in: context), node, context) }
            // Mask and arrow groups already describe their own clipping.
            if node["inkpad:mask"] != nil { return try maskGroup(node, in: context) }
            if node["inkpad:d"] != nil { return try arrowGroup(node, in: context) }
            return try clipped(group(node, in: context), node, context)
        case "use":
            return try clipped(use(node, in: context), node, context)
        case "svg":
            return try clipped(nestedSVG(node, in: context), node, context)
        case "switch":
            return try clipped(firstDrawn(node, in: context), node, context)
        case "defs", "symbol", "clipPath", "mask", "marker", "pattern", "linearGradient", "radialGradient",
             "metadata", "title", "desc", "style", "script", "filter", "font":
            return []
        case "path", "rect", "circle", "ellipse", "line", "polyline", "polygon", "image", "text":
            return try clipped(leaf(node, in: context), node, context)
        case "foreignObject":
            warn("Skipped <foreignObject>")
            return []
        default:
            return try clipped(children(of: node, in: context), node, context)
        }
    }

    private mutating func leaf(_ node: SVGNode, in context: SVGContext) throws -> [Element] {
        switch node.name {
        case "image": image(node, in: context)
        case "text": try text(node, in: context)
        default: try shape(node, in: context)
        }
    }

    private mutating func clipped(_ elements: [Element], _ node: SVGNode, _ context: SVGContext) throws -> [Element] {
        guard let reference = node["clip-path"], reference != "none" else { return elements }
        return try clip(elements, to: reference, in: context)
    }

    private mutating func firstDrawn(_ node: SVGNode, in context: SVGContext) throws -> [Element] {
        for child in node.children {
            let elements = try convert(child, in: context)
            if !elements.isEmpty { return elements }
        }
        return []
    }

    /// Guards against reference cycles, runaway expansion and deep nesting.
    mutating func enter(_ node: SVGNode, depth: Int) throws {
        visits += 1
        guard depth <= Self.maximumDepth, visits <= Self.maximumVisits else { throw SVGImportError.tooComplex }
        // The first conversion is bounded by the size of the file; only what
        // references repeat needs a budget.
        if !converted.insert(ObjectIdentifier(node)).inserted { try spend(node.weight) }
        active.insert(ObjectIdentifier(node))
    }

    /// Charges for bytes that references cause to be read again.
    mutating func spend(_ bytes: Int) throws {
        reread += bytes
        guard reread <= Self.maximumRereadBytes else { throw SVGImportError.tooComplex }
    }

    /// Laying text out costs far more per byte than reading it.
    mutating func spendLayout(_ string: String) throws {
        laidOut += string.utf8.count
        guard laidOut <= Self.maximumLaidOutBytes else { throw SVGImportError.tooComplex }
    }

    mutating func leave(_ node: SVGNode) {
        active.remove(ObjectIdentifier(node))
    }

    /// The referenced node, unless following the reference would recurse.
    mutating func target(_ id: String?) -> SVGNode? {
        guard let id else { return nil }
        guard let node = document.ids[id] else {
            warn("Missing reference #\(id)")
            return nil
        }
        guard !active.contains(ObjectIdentifier(node)) else {
            warn("Recursive reference #\(id)")
            return nil
        }
        return node
    }

    // MARK: Effects

    func opacity(_ value: String?) -> Double {
        guard let value, let v = SVGValues.length(value, relativeTo: 1) else { return 1 }
        return min(1, max(0, v))
    }

    mutating func effects(of node: SVGNode, in context: SVGContext) -> SVGEffects {
        var result = SVGEffects()
        result.opacity = opacity(node["opacity"])
        if let name = node["inkpad:blendMode"], let mode = InkBlendMode(inkpadName: name) {
            result.blend = mode
        } else if let name = node["mix-blend-mode"], let mode = InkBlendMode(svgName: name) {
            result.blend = mode
        }
        if let source = node["inkpad:shadowColor"] {
            if let color = SVGValues.color(source) {
                func value(_ key: String) -> Double {
                    let v = node[key].flatMap { Double($0) } ?? 0
                    return v.isFinite && abs(v) <= 1e6 ? v : 0
                }
                let alpha = node["inkpad:shadowOpacity"].flatMap { Double($0) } ?? 1
                result.shadow = DropShadow(color: color.withAlpha(alpha), radius: max(0, value("inkpad:shadowRadius")),
                                           offset: value("inkpad:shadowOffset"), angle: value("inkpad:shadowAngle"))
            } else {
                warn("Invalid shadow colour \(source)")
            }
        }
        if node["display"] == "none" { result.opacity = 0 }
        return result
    }

    /// Effects of something painted: hidden objects are kept but transparent, as
    /// the legacy app did.
    mutating func paintedEffects(of node: SVGNode, in context: SVGContext) -> SVGEffects {
        var result = effects(of: node, in: context)
        let visibility = context.style["visibility"]
        if visibility == "hidden" || visibility == "collapse" { result.opacity = 0 }
        return result
    }

    static func element(_ content: Element.Content, _ effects: SVGEffects) -> Element {
        Element(content: content, opacity: effects.opacity, blendMode: effects.blend, shadow: effects.shadow)
    }

    /// Applies a container's effects to its contents, grouping only if needed.
    static func wrap(_ elements: [Element], _ effects: SVGEffects) -> [Element] {
        guard !elements.isEmpty else { return [] }
        if elements.count == 1 {
            var only = elements[0]
            let blendClash = effects.blend != .normal && only.blendMode != .normal
            let shadowClash = effects.shadow != nil && only.shadow != nil
            if !blendClash, !shadowClash {
                only.opacity *= effects.opacity
                if effects.blend != .normal { only.blendMode = effects.blend }
                if let shadow = effects.shadow { only.shadow = shadow }
                return [only]
            }
        }
        return [element(.group(elements), effects)]
    }

    // MARK: Containers

    private mutating func children(of node: SVGNode, in context: SVGContext) throws -> [Element] {
        var result: [Element] = []
        for child in node.children { result += try convert(child, in: context) }
        return result
    }

    private mutating func group(_ node: SVGNode, in context: SVGContext) throws -> [Element] {
        let contents = try children(of: node, in: context)
        let effects = effects(of: node, in: context)
        if node["inkpad:group"] != nil { return [Self.element(.group(contents), effects)] }
        return Self.wrap(contents, effects)
    }

    /// A mirror or repeat: the sources are read, the written copies are not.
    private mutating func replica(_ node: SVGNode, in context: SVGContext) throws -> [Element] {
        guard let json = node["inkpad:replica"],
              let saved = try? ArchiveJSON.decoder().decode(Replicator.self, from: Data(json.utf8)),
              let source = node.children.first(where: { $0["inkpad:role"] == "source" }),
              let inner = self.context(for: source, in: context) else {
            warn("Unreadable repeat; its copies are kept as objects")
            return try group(node, in: context)
        }
        var replicator = ModelSanitizer.replicator(saved)
        replicator.frame = replicator.frame.concatenating(context.transform)
        let sources = try children(of: source, in: inner)
        return [Self.element(.replica(replicator, sources), effects(of: node, in: context))]
    }

    // MARK: Patterns

    /// Reads a pattern written by LibrePath, or a plain tiled one.
    mutating func patternPaint(_ node: SVGNode, in context: SVGContext, bounds: Rect?) -> (Fill?, FillTransform?)? {
        let own = node.transformAttribute("patternTransform")
        func placed(_ use: PatternFill, _ transform: Transform) -> (Fill?, FillTransform?)? {
            guard SVGTransformParser.isFinite(transform) else { return nil }
            return (.pattern(use), FillTransform(start: .zero, end: .zero, transform: transform))
        }

        if let json = node["inkpad:fill"], let link = node["inkpad:tile"], link.hasPrefix("#"),
           let saved = try? ArchiveJSON.decoder().decode(PatternFill.self, from: Data(json.utf8)),
           let tile = document.ids[String(link.dropFirst())] {
            var use = ModelSanitizer.pattern(saved)
            guard let id = savedTile(tile, as: use.pattern, in: context) else { return nil }
            use.pattern = id
            return placed(use, own.concatenating(context.transform))
        }

        var attributes = node.attributes
        var owner = node
        var seen: Set<ObjectIdentifier> = [ObjectIdentifier(node)]
        while let next = owner.linkedID.flatMap({ document.ids[$0] }), next.name == "pattern",
              seen.insert(ObjectIdentifier(next)).inserted, seen.count < 32 {
            attributes.merge(next.attributes) { nearer, _ in nearer }
            if owner.children.isEmpty { owner = next } else { break }
        }
        let relative = attributes["patternUnits"] != "userSpaceOnUse"
        func value(_ key: String, _ bound: Double) -> Double {
            let reference = relative ? 1 : bound
            let v = attributes[key].flatMap { SVGValues.length($0, relativeTo: reference) } ?? 0
            return relative ? v * bound : v
        }
        let box = bounds ?? Rect(origin: .zero, size: context.viewport)
        let width = value("width", relative ? box.width : context.viewport.width)
        let height = value("height", relative ? box.height : context.viewport.height)
        var origin = Vec2(value("x", relative ? box.width : context.viewport.width),
                          value("y", relative ? box.height : context.viewport.height))
        if relative { origin += box.origin }
        guard width >= 1, height >= 1, width.isFinite, height.isFinite else { return nil }

        let id: PatternID
        if let cached = tileCache[ObjectIdentifier(owner)] {
            id = cached
        } else {
            id = .fresh()
            guard addTile(id, from: owner, name: "Pattern", size: Size2(width, height), in: context) else { return nil }
        }
        return placed(PatternFill(pattern: id),
                      Transform.translation(origin).concatenating(own).concatenating(context.transform))
    }

    /// A tile written by LibrePath, under the name it has in this drawing.
    private mutating func savedTile(_ tile: SVGNode, as id: PatternID, in context: SVGContext) -> PatternID? {
        if let known = tileCache[ObjectIdentifier(tile)] { return known }
        let width = tile["inkpad:width"].flatMap { Double($0) } ?? 0
        let height = tile["inkpad:height"].flatMap { Double($0) } ?? 0
        return addTile(id, from: tile, name: tile["inkpad:tileName"] ?? "Pattern", size: Size2(width, height),
                       in: context) ? id : nil
    }

    private mutating func addTile(_ id: PatternID, from node: SVGNode, name: String, size: Size2,
                                  in context: SVGContext) -> Bool {
        guard patterns.count < ModelSanitizer.maximumTiles, !active.contains(ObjectIdentifier(node)),
              size.width >= 1, size.height >= 1 else { return false }
        // Tile artwork is in its own coordinates, not those of what uses it.
        var inner = SVGContext()
        inner.viewport = size
        inner.depth = context.depth + 1
        do {
            try enter(node, depth: inner.depth)
            defer { leave(node) }
            let elements = try children(of: node, in: inner)
            guard !elements.isEmpty else { return false }
            patterns[id] = PatternTile(name: name, elements: elements,
                                       size: Size2(ModelSanitizer.size(size.width), ModelSanitizer.size(size.height)))
            tileCache[ObjectIdentifier(node)] = id
            return true
        } catch {
            warn("Skipped a pattern that is too complex")
            return false
        }
    }

    private mutating func nestedSVG(_ node: SVGNode, in parent: SVGContext) throws -> [Element] {
        var context = parent
        func value(_ key: String, _ bound: Double) -> Double? { node[key].flatMap { SVGValues.length($0, relativeTo: bound) } }
        let width = value("width", parent.viewport.width) ?? parent.viewport.width
        let height = value("height", parent.viewport.height) ?? parent.viewport.height
        guard width > 0, height > 0 else { return [] }
        let x = value("x", parent.viewport.width) ?? 0
        let y = value("y", parent.viewport.height) ?? 0
        context.transform = Transform.translation(x, y).concatenating(context.transform)
        context.viewport = Size2(width, height)
        applyViewBox(of: node, to: &context)
        return Self.wrap(try children(of: node, in: context), effects(of: node, in: context))
    }

    private struct Reference {
        var target: SVGNode
        /// Position and inherited style given by the `use` element.
        var context: SVGContext
        /// Set when the target establishes its own viewport.
        var viewport: SVGContext?
    }

    private mutating func use(_ node: SVGNode, in parent: SVGContext) throws -> [Element] {
        guard let reference = reference(from: node, in: parent) else { return [] }
        let contents: [Element]
        if let viewport = reference.viewport {
            contents = try symbol(reference.target, in: viewport)
        } else {
            contents = try convert(reference.target, in: reference.context)
        }
        return finishUse(contents, node, reference.context)
    }

    private mutating func reference(from node: SVGNode, in parent: SVGContext) -> Reference? {
        guard let target = target(node.linkedID) else { return nil }
        var context = parent
        func value(_ key: String, _ bound: Double) -> Double? { node[key].flatMap { SVGValues.length($0, relativeTo: bound) } }
        let x = value("x", parent.viewport.width) ?? 0
        let y = value("y", parent.viewport.height) ?? 0
        context.transform = Transform.translation(x, y).concatenating(context.transform)
        guard target.name == "symbol" || target.name == "svg" else {
            return Reference(target: target, context: context)
        }

        func dimension(_ key: String, _ bound: Double) -> Double {
            value(key, bound) ?? target[key].flatMap { SVGValues.length($0, relativeTo: bound) } ?? bound
        }
        let width = dimension("width", parent.viewport.width)
        let height = dimension("height", parent.viewport.height)
        guard width > 0, height > 0, var inner = self.context(for: target, in: context) else { return nil }
        inner.viewport = Size2(width, height)
        applyViewBox(of: target, to: &inner)
        return Reference(target: target, context: context, viewport: inner)
    }

    private mutating func symbol(_ node: SVGNode, in context: SVGContext) throws -> [Element] {
        try enter(node, depth: context.depth)
        defer { leave(node) }
        return Self.wrap(try children(of: node, in: context), effects(of: node, in: context))
    }

    private mutating func finishUse(_ contents: [Element], _ node: SVGNode, _ context: SVGContext) -> [Element] {
        var result = Self.wrap(contents, effects(of: node, in: context))
        // Arrowheads named on the reference belong to the copy.
        if result.count == 1, var style = result[0].style, style.stroke != nil {
            addArrows(from: node, to: &style.stroke)
            result[0].style = style
        }
        return result
    }

    // MARK: Shapes

    /// Outlines in user space.
    private mutating func outlines(_ node: SVGNode, in context: SVGContext) -> [PathData] {
        if let cached = pathCache[ObjectIdentifier(node)] { return cached }
        let width = context.viewport.width, height = context.viewport.height
        func value(_ key: String, _ bound: Double) -> Double? { node[key].flatMap { SVGValues.length($0, relativeTo: bound) } }

        switch node.name {
        case "path":
            let paths = SVGPathParser.parse(node["d"] ?? "", keepingEmptySubpaths: node["inkpad:compound"] != nil)
            pathCache[ObjectIdentifier(node)] = paths
            return paths
        case "rect":
            let x = value("x", width) ?? 0, y = value("y", height) ?? 0
            let w = value("width", width) ?? 0, h = value("height", height) ?? 0
            guard w > 0, h > 0 else { return [] }
            var rx = value("rx", width), ry = value("ry", height)
            rx = rx.flatMap { $0 >= 0 ? $0 : nil }
            ry = ry.flatMap { $0 >= 0 ? $0 : nil }
            let cornerX = min(rx ?? ry ?? 0, w / 2), cornerY = min(ry ?? rx ?? 0, h / 2)
            guard cornerX > 0, cornerY > 0 else { return [.rectangle(Rect(x: x, y: y, width: w, height: h))] }
            var b = PathBuilder()
            func arc(_ px: Double, _ py: Double) {
                b.arc(rx: cornerX, ry: cornerY, rotation: 0, large: false, sweep: true, to: Vec2(px, py))
            }
            func line(_ px: Double, _ py: Double) {
                let p = Vec2(px, py)
                if p.distance(to: b.current) > 1e-9 { b.line(to: p) }
            }
            b.move(to: Vec2(x + cornerX, y))
            line(x + w - cornerX, y)
            arc(x + w, y + cornerY)
            line(x + w, y + h - cornerY)
            arc(x + w - cornerX, y + h)
            line(x + cornerX, y + h)
            arc(x, y + h - cornerY)
            line(x, y + cornerY)
            arc(x + cornerX, y)
            b.close()
            return b.finish(keepingEmptySubpaths: false)
        case "circle", "ellipse":
            let cx = value("cx", width) ?? 0, cy = value("cy", height) ?? 0
            let rx: Double, ry: Double
            if node.name == "circle" {
                rx = value("r", context.diagonal) ?? 0
                ry = rx
            } else {
                let a = value("rx", width), b = value("ry", height)
                rx = a ?? b ?? 0
                ry = b ?? a ?? 0
            }
            guard rx > 0, ry > 0 else { return [] }
            return [.oval(in: Rect(x: cx - rx, y: cy - ry, width: rx * 2, height: ry * 2))]
        case "line":
            return [.line(from: Vec2(value("x1", width) ?? 0, value("y1", height) ?? 0),
                          to: Vec2(value("x2", width) ?? 0, value("y2", height) ?? 0))]
        case "polyline", "polygon":
            // Independent of the viewport, so worth keeping like path data.
            let numbers = SVGScanner.numbers(in: node["points"] ?? "")
            guard numbers.count >= 2, numbers.allSatisfy({ abs($0) <= SVGPathParser.coordinateLimit }) else { return [] }
            var b = PathBuilder()
            b.move(to: Vec2(numbers[0], numbers[1]))
            for i in stride(from: 2, to: numbers.count - 1, by: 2) { b.line(to: Vec2(numbers[i], numbers[i + 1])) }
            if node.name == "polygon" { b.close() }
            let paths = b.finish(keepingEmptySubpaths: false)
            pathCache[ObjectIdentifier(node)] = paths
            return paths
        default:
            return []
        }
    }

    /// Outlines of a shape node in document space, checked and counted.
    mutating func documentOutlines(_ local: [PathData], _ transform: Transform) throws -> [PathData] {
        pathNodes += local.reduce(0) { $0 + $1.nodes.count }
        guard pathNodes <= Self.maximumPathNodes else { throw SVGImportError.tooComplex }
        let result = local.map { $0.transformed(transform) }
        let limit = SVGPathParser.coordinateLimit
        let usable = result.allSatisfy { path in
            path.nodes.allSatisfy {
                [$0.inPoint, $0.anchor, $0.outPoint].allSatisfy { abs($0.x) <= limit && abs($0.y) <= limit }
            }
        }
        if !usable {
            warn("Skipped a shape with unusable coordinates")
            return []
        }
        return result
    }

    private mutating func shape(_ node: SVGNode, in context: SVGContext) throws -> [Element] {
        let local = outlines(node, in: context)
        let paths = try documentOutlines(local, context.transform)
        guard !paths.isEmpty else { return [] }
        var style = paint(node, in: context, bounds: Rect.union(local.map(\.bounds)), strokeScale: context.scale)
        addArrows(from: node, to: &style.stroke)
        let content: Element.Content = paths.count == 1 && node["inkpad:compound"] == nil
            ? .path(paths[0], style) : .compoundPath(paths, style)
        return [Self.element(content, paintedEffects(of: node, in: context))]
    }

    func addArrows(from node: SVGNode, to stroke: inout LineStyle?) {
        guard stroke != nil else { return }
        if let kind = node["inkpad:startArrow"].flatMap(ArrowheadKind.init(rawValue:)) { stroke?.startArrow = kind }
        if let kind = node["inkpad:endArrow"].flatMap(ArrowheadKind.init(rawValue:)) { stroke?.endArrow = kind }
    }

    // MARK: Images

    static func dataURI(_ uri: String) -> (data: Data, header: String)? {
        guard uri.hasPrefix("data:"), let comma = uri.firstIndex(of: ",") else { return nil }
        let header = String(uri[uri.index(uri.startIndex, offsetBy: 5)..<comma])
        guard header.hasSuffix("base64"),
              let data = Data(base64Encoded: String(uri[uri.index(after: comma)...]), options: .ignoreUnknownCharacters),
              !data.isEmpty else { return nil }
        return (data, header)
    }

    private mutating func imageID(_ node: SVGNode) -> ImageID? {
        if let cached = imageCache[ObjectIdentifier(node)] { return cached }
        var result: ImageID?
        if let link = node.link?.trimmingCharacters(in: .whitespacesAndNewlines), let (data, _) = Self.dataURI(link),
           let header = ImageHeader(data: data) {
            let id = ImageID(hashing: data)
            images[id] = ImageAsset(data: data, pixelSize: header.pixelSize, mimeType: header.mimeType)
            result = id
        } else {
            warn("Could not load an image; only embedded PNG, JPEG and GIF are supported")
        }
        imageCache[ObjectIdentifier(node)] = .some(result)
        return result
    }

    private mutating func image(_ node: SVGNode, in context: SVGContext) -> [Element] {
        guard let id = imageID(node), let asset = images[id] else { return [] }
        func value(_ key: String, _ bound: Double) -> Double? { node[key].flatMap { SVGValues.length($0, relativeTo: bound) } }
        let x = value("x", context.viewport.width) ?? 0
        let y = value("y", context.viewport.height) ?? 0
        let width = value("width", context.viewport.width) ?? asset.pixelSize.width
        let height = value("height", context.viewport.height) ?? asset.pixelSize.height
        guard width > 0, height > 0 else { return [] }
        let transform = Self.aspectTransform(node["preserveAspectRatio"], content: asset.naturalBounds,
                                             box: Rect(x: x, y: y, width: width, height: height))
            .concatenating(context.transform)
        guard SVGTransformParser.isFinite(transform) else { return [] }
        return [Self.element(.image(id, transform), paintedEffects(of: node, in: context))]
    }

    // MARK: Clipping and masks

    static func funcIRI(_ value: String) -> (id: String, rest: String)? {
        let source = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard source.hasPrefix("url("), let close = source.firstIndex(of: ")") else { return nil }
        var inner = source[source.index(source.startIndex, offsetBy: 4)..<close].trimmingCharacters(in: .whitespaces)
        inner = inner.trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
        guard inner.hasPrefix("#") else { return nil }
        let rest = source[source.index(after: close)...].trimmingCharacters(in: .whitespaces)
        return (String(inner.dropFirst()), rest)
    }

    /// Turns a clip path into a masking shape around `elements`.
    private mutating func clip(_ elements: [Element], to reference: String, in context: SVGContext) throws -> [Element] {
        guard !elements.isEmpty else { return [] }
        guard let id = Self.funcIRI(reference)?.id, let node = target(id), node.name == "clipPath",
              var inner = self.context(for: node, in: context) else {
            warn("Unusable clip path \(reference)")
            return elements
        }
        try enter(node, depth: inner.depth)
        defer { leave(node) }
        inner.clipping = true
        inner.style["visibility"] = nil
        if node["clipPathUnits"] == "objectBoundingBox" {
            let geometry = ElementGeometry(images: images, textEngine: textEngine)
            guard let box = geometry.bounds(of: elements) else { return elements }
            inner.transform = (node["transform"].map(SVGTransformParser.parse) ?? .identity)
                .concatenating(.scale(box.width, box.height))
                .concatenating(.translation(box.origin))
        }

        let shapes = try children(of: node, in: inner)
        var contours: [PathData] = []
        var rule = FillRule.nonZero
        func collect(_ element: Element) {
            contours += element.contours
            if let style = element.style, style.fillRule == .evenOdd { rule = .evenOdd }
            element.children?.forEach(collect)
        }
        shapes.forEach(collect)

        var masked = elements
        if masked.count == 1, let inside = masked[0].children, masked[0].opacity == 1, masked[0].blendMode == .normal,
           masked[0].shadow == nil {
            masked = inside
        }
        let style = Style(fillRule: rule, masked: masked)
        if contours.count == 1 { return [Element(content: .path(contours[0], style))] }
        if contours.count > 1 { return [Element(content: .compoundPath(contours, style))] }
        // Text can also be a clipping shape.
        if shapes.count == 1, case .text(let box, _) = shapes[0].content {
            return [Element(content: .text(box, style))]
        }
        warn("Empty or unsupported clip path \(reference)")
        return elements
    }

    /// A shape written by LibrePath with its clipped contents, see the exporter.
    private struct MaskParts {
        var fillUse: SVGNode?
        var strokeUse: SVGNode?
        var strokeGroup: SVGNode?
        var contents: SVGNode?

        init(_ node: SVGNode) {
            for child in node.children {
                switch child.name {
                case "use":
                    if let fill = child["fill"], fill != "none", fillUse == nil { fillUse = child }
                    if let stroke = child["stroke"], stroke != "none", strokeUse == nil { strokeUse = child }
                case "g":
                    if child["clip-path"] != nil, contents == nil {
                        contents = child
                    } else {
                        strokeGroup = child
                    }
                default:
                    break
                }
            }
        }
    }

    /// Kept apart from `maskShape` so that nested masks use little stack.
    private mutating func maskGroup(_ node: SVGNode, in context: SVGContext) throws -> [Element] {
        let parts = MaskParts(node)
        var masked: [Element] = []
        if let contents = parts.contents, let inner = self.context(for: contents, in: context) {
            masked = try children(of: contents, in: inner)
        }
        return try maskShape(node, parts, masked, in: context)
    }

    private mutating func maskShape(_ node: SVGNode, _ parts: MaskParts, _ masked: [Element],
                                    in context: SVGContext) throws -> [Element] {
        let id = node["inkpad:mask"].flatMap { $0.hasPrefix("#") ? String($0.dropFirst()) : nil }
        guard let shapeNode = target(id) else { return Self.wrap(masked, effects(of: node, in: context)) }

        // Each reference gives the shape as painted by that reference.
        func instance(_ use: SVGNode) throws -> Element? { try convert(use, in: context).first }
        let fillInstance = try parts.fillUse.flatMap(instance)
        let strokeInstance = try parts.strokeUse.flatMap(instance)
        var base = fillInstance ?? strokeInstance
        if base == nil {
            var bare = context
            bare.style["fill"] = "none"
            bare.style["stroke"] = "none"
            base = try convert(shapeNode, in: bare).first
        }
        guard let shape = base, shape.style != nil else {
            warn("Mask #\(id ?? "") is not a shape")
            return Self.wrap(masked, effects(of: node, in: context))
        }

        let fillSource = fillInstance?.style
        var style = Style(fill: fillSource?.fill, fillTransform: fillSource?.fillTransform,
                          stroke: strokeInstance?.style?.stroke, masked: masked)
        if shapeNode["clip-rule"] == "evenodd" || shapeNode["fill-rule"] == "evenodd" { style.fillRule = .evenOdd }
        if let group = parts.strokeGroup, let stroke = try groupStroke(group, in: context) { style.stroke = stroke }
        addArrows(from: node, to: &style.stroke)

        var result = Self.element(shape.content, paintedEffects(of: node, in: context))
        result.style = style
        return [result]
    }

    /// The stroke of an arrowed path, whose opacity lives on the group.
    private mutating func groupStroke(_ group: SVGNode, in context: SVGContext) throws -> LineStyle? {
        guard let inner = self.context(for: group, in: context) else { return nil }
        if let json = group["inkpad:stroke"] {
            guard let saved = try? ArchiveJSON.decoder().decode(LineStyle.self, from: Data(json.utf8)),
                  var stroke = ModelSanitizer.style(Style(stroke: saved)).stroke else {
                warn("Unreadable stroke")
                return nil
            }
            stroke.width *= inner.scale
            stroke.dash = stroke.dash.map { $0 * inner.scale }
            if inner.transform.determinant < 0 {
                stroke.profile = stroke.profile?.mirrored
                stroke.brush?.flips.toggle()
            }
            if let brush = stroke.brush {
                let tile = group["inkpad:tile"].flatMap { document.ids[String($0.dropFirst())] }
                if let id = tile.flatMap({ savedTile($0, as: brush.pattern, in: context) }) {
                    stroke.brush?.pattern = id
                } else {
                    stroke.brush = nil
                }
            }
            return stroke
        }
        guard let line = group.children.first(where: { $0.name == "path" && $0["stroke"] != nil }),
              let lineContext = self.context(for: line, in: inner) else { return nil }
        var stroke = paint(line, in: lineContext, bounds: nil, strokeScale: lineContext.scale).stroke
        if let color = stroke?.color {
            stroke?.color = color.withAlpha(color.alpha * opacity(group["opacity"]))
        }
        return stroke
    }

    /// A path with arrowheads: the true outline is on the group, the children
    /// only draw it.
    private mutating func arrowGroup(_ node: SVGNode, in context: SVGContext) throws -> [Element] {
        let compound = node["inkpad:compound"] != nil
        let local = SVGPathParser.parse(node["inkpad:d"] ?? "", keepingEmptySubpaths: compound)
        let paths = try documentOutlines(local, context.transform)
        guard !paths.isEmpty else { return [] }

        var style = Style()
        for child in node.children {
            guard let inner = self.context(for: child, in: context) else { continue }
            if child["inkpad:role"] == "fill" {
                let painted = paint(child, in: inner, bounds: Rect.union(local.map(\.bounds)), strokeScale: inner.scale)
                style.fill = painted.fill
                style.fillTransform = painted.fillTransform
                style.fillRule = painted.fillRule
            } else if child["inkpad:role"] == "stroke" {
                style.stroke = try groupStroke(child, in: context)
            }
        }
        if node["fill-rule"] == "evenodd" { style.fillRule = .evenOdd }
        addArrows(from: node, to: &style.stroke)
        let content: Element.Content = paths.count == 1 && !compound ? .path(paths[0], style) : .compoundPath(paths, style)
        return [Self.element(content, paintedEffects(of: node, in: context))]
    }
}

extension SVGNode {
    func transformAttribute(_ name: String) -> Transform {
        self[name].map(SVGTransformParser.parse) ?? .identity
    }
}
