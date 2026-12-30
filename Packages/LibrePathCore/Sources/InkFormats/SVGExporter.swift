import Foundation
import InkGeometry
import InkModel

/// Writes a drawing as SVG 1.1. Attributes in the `inkpad` namespace carry what
/// SVG cannot express, so that importing the result restores the objects.
public struct SVGExporter: Sendable {
    public static let inkpadNamespace = "http://taptrix.com/inkpad/svg_extensions"

    public var textEngine: any TextLayoutEngine
    public var areaEngine: any PathBooleanEngine

    public init(textEngine: any TextLayoutEngine,
                areaEngine: any PathBooleanEngine = UnavailablePathBooleanEngine()) {
        self.textEngine = textEngine
        self.areaEngine = areaEngine
    }

    /// UTF-8 encoded SVG. `thumbnail` is JPEG data kept in the file's metadata.
    public func export(_ drawing: Drawing, thumbnail: Data? = nil) -> Data {
        var session = Session(drawing: drawing, textEngine: textEngine, areaEngine: areaEngine)
        return session.document(thumbnail: thumbnail)
    }

    // MARK: Formatting

    /// Zero below 1e-9, whole numbers in full, and otherwise what `%.9g` gives.
    static func number(_ value: Double) -> String {
        var out: [UInt8] = []
        appendNumber(value, to: &out)
        return String(decoding: out, as: UTF8.self)
    }

    /// `number` without the cost of `String(format:)`, which a large drawing
    /// calls hundreds of thousands of times.
    static func appendNumber(_ value: Double, to out: inout [UInt8]) {
        let magnitude = abs(value)
        guard value.isFinite, magnitude >= 1e-9 else {
            out.append(UInt8(ascii: "0"))
            return
        }
        // Fractions this large are too rare to be worth handling here.
        guard magnitude < 1e15 else {
            out.append(contentsOf: String(format: "%.9g", value).utf8)
            return
        }
        if value < 0 { out.append(UInt8(ascii: "-")) }
        if value == value.rounded() {
            NodeArrays.appendDigits(UInt64(magnitude), to: &out)
        } else {
            appendNineDigits(magnitude, to: &out)
        }
    }

    private static let powersOfTen: [UInt64] = (0...19).reduce(into: []) { result, _ in
        result.append(result.last.map { $0 * 10 } ?? 1)
    }

    /// `%.9g` for a fraction from 1e-9 up to 1e15, in exact integer arithmetic:
    /// the value is rounded from all of its binary digits, ties to even, as
    /// printf does.
    private static func appendNineDigits(_ value: Double, to out: inout [UInt8]) {
        // value == significand / 2^shift, and shift is between 3 and 82.
        let significand = UInt128(value.significandBitPattern | 1 << 52)
        let shift = 1075 - Int(value.exponentBitPattern)
        var exponent = Int(log10(value).rounded(.down))
        var digits: UInt64 = 0
        var roundsUp = false
        while true {
            let scale = 8 - exponent
            let numerator = scale > 0 ? significand * UInt128(powersOfTen[scale]) : significand
            let denominator = (scale < 0 ? UInt128(powersOfTen[-scale]) : 1) << shift
            let quotient = numerator / denominator
            let twice = (numerator - quotient * denominator) * 2
            digits = UInt64(quotient)
            roundsUp = twice > denominator || (twice == denominator && digits & 1 == 1)
            // The logarithm can be one off next to a power of ten.
            if digits >= 1_000_000_000 {
                exponent += 1
            } else if digits < 100_000_000 {
                exponent -= 1
            } else {
                break
            }
        }
        if roundsUp { digits += 1 }
        if digits == 1_000_000_000 {
            digits = 100_000_000
            exponent += 1
        }

        var count = 9
        while digits % 10 == 0 {
            digits /= 10
            count -= 1
        }
        /// The digits at positions `range`, counted from the first.
        func append(_ range: Range<Int>) {
            for i in range { out.append(UInt8(ascii: "0") + UInt8(digits / powersOfTen[count - 1 - i] % 10)) }
        }
        if exponent < -4 || exponent >= 9 {
            append(0..<1)
            if count > 1 {
                out.append(UInt8(ascii: "."))
                append(1..<count)
            }
            out.append(UInt8(ascii: "e"))
            out.append(UInt8(ascii: exponent < 0 ? "-" : "+"))
            if abs(exponent) < 10 { out.append(UInt8(ascii: "0")) }
            NodeArrays.appendDigits(UInt64(abs(exponent)), to: &out)
        } else if exponent >= 0 {
            append(0..<min(count, exponent + 1))
            for _ in count..<max(count, exponent + 1) { out.append(UInt8(ascii: "0")) }
            if count > exponent + 1 {
                out.append(UInt8(ascii: "."))
                append((exponent + 1)..<count)
            }
        } else {
            out.append(contentsOf: "0.".utf8)
            for _ in 0..<(-exponent - 1) { out.append(UInt8(ascii: "0")) }
            append(0..<count)
        }
    }

    static func matrix(_ t: Transform) -> String {
        "matrix(\([t.a, t.b, t.c, t.d, t.tx, t.ty].map(number).joined(separator: " ")))"
    }

    static func pathData(_ path: PathData) -> String { pathData([path]) }

    static func pathData(_ paths: [PathData]) -> String {
        var out: [UInt8] = []
        // Enough for a curve at every node.
        out.reserveCapacity(paths.reduce(0) { $0 + $1.nodes.count } * 72 + paths.count * 32)
        for path in paths { appendPathData(path, to: &out) }
        return String(decoding: out, as: UTF8.self)
    }

    private static func appendPathData(_ path: PathData, to out: inout [UInt8]) {
        let nodes = path.nodes
        guard let first = nodes.first else { return }
        func point(_ p: Vec2) {
            appendNumber(p.x, to: &out)
            out.append(UInt8(ascii: " "))
            appendNumber(p.y, to: &out)
        }
        out.append(UInt8(ascii: "M"))
        point(first.anchor)
        let count = path.closed ? nodes.count + 1 : nodes.count
        var previous = first
        for i in 1..<max(1, count) {
            let node = nodes[i % nodes.count]
            if !previous.hasOutPoint && !node.hasInPoint {
                out.append(UInt8(ascii: "L"))
                point(node.anchor)
            } else {
                out.append(UInt8(ascii: "C"))
                point(previous.outPoint)
                out.append(UInt8(ascii: " "))
                point(node.inPoint)
                out.append(UInt8(ascii: " "))
                point(node.anchor)
            }
            previous = node
        }
        if path.closed { out.append(UInt8(ascii: "Z")) }
    }

    /// Settings that SVG has no words for, carried in an attribute.
    static func json(_ value: some Encodable) -> String {
        guard let data = try? ArchiveJSON.encoder().encode(value) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }
}

/// The state of one export: identifiers handed out and shared definitions.
private struct Session {
    let drawing: Drawing
    let textEngine: any TextLayoutEngine
    /// SVG has no words for effects, so their result is written.
    let effects: ElementGeometry
    let definitions = XMLNode("defs")
    private var counters: [String: Int] = [:]
    private var usedIDs: Set<String> = []
    private var imageIDs: [ImageID: String] = [:]
    /// Definition of each pattern's artwork, once written.
    private var tileIDs: [PatternID: String] = [:]
    private var openTiles: Set<PatternID> = []

    init(drawing: Drawing, textEngine: any TextLayoutEngine, areaEngine: any PathBooleanEngine) {
        self.drawing = drawing
        self.textEngine = textEngine
        var geometry = ElementGeometry(drawing: drawing, textEngine: textEngine, areaEngine: areaEngine)
        geometry.tolerance = ElementGeometry.fineTolerance
        effects = geometry
    }

    private typealias F = SVGExporter

    private mutating func uniqueID(_ prefix: String) -> String {
        while true {
            let n = (counters[prefix] ?? 0) + 1
            counters[prefix] = n
            let id = n == 1 ? prefix : "\(prefix)_\(n)"
            if usedIDs.insert(id).inserted { return id }
        }
    }

    // MARK: Document

    mutating func document(thumbnail: Data?) -> Data {
        let width = F.number(drawing.size.width)
        let height = F.number(drawing.size.height)
        let svg = XMLNode("svg", [
            "version": "1.1",
            "xmlns": "http://www.w3.org/2000/svg",
            "xmlns:xlink": "http://www.w3.org/1999/xlink",
            "xmlns:inkpad": F.inkpadNamespace,
            "width": width + "pt",
            "height": height + "pt",
            "viewBox": "0,0,\(width),\(height)",
        ])

        if let thumbnail {
            let metadata = XMLNode("metadata")
            metadata.add(XMLNode("inkpad:thumbnail",
                                 ["xlink:href": "data:image/jpeg;base64,\(thumbnail.base64EncodedString())"]))
            svg.add(metadata)
        }
        svg.add(settingsNode())

        let referenced = drawing.referencedImageIDs
        for (id, asset) in drawing.images.sorted(by: { $0.key.sha256 < $1.key.sha256 }) where referenced.contains(id) {
            let name = uniqueID("Image")
            imageIDs[id] = name
            definitions.add(XMLNode("image", [
                "id": name,
                "overflow": "visible",
                "width": F.number(asset.pixelSize.width),
                "height": F.number(asset.pixelSize.height),
                "xlink:href": "data:\(asset.mimeType);base64,\(asset.data.base64EncodedString())",
            ]))
        }

        let layers = drawing.layers.filter { $0.editsPattern == nil }.map { layerNode($0) }
        svg.add(definitions)
        layers.forEach(svg.add)

        var output: [UInt8] = []
        output.reserveCapacity(svg.approximateSize)
        output.append(contentsOf: "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<!-- Created with LibrePath -->\n".utf8)
        svg.write(into: &output)
        output.append(UInt8(ascii: "\n"))
        return Data(output)
    }

    private func settingsNode() -> XMLNode {
        let settings = drawing.settings
        func flag(_ b: Bool) -> String { b ? "1" : "0" }
        var values: [(String, String)] = [
            ("Units", settings.units.rawValue),
            ("GridSpacing", F.number(settings.gridSpacing)),
            ("ShowGrid", flag(settings.showGrid)),
            ("SnapToGrid", flag(settings.snapToGrid)),
            ("SnapToPoints", flag(settings.snapToPoints)),
            ("SnapToEdges", flag(settings.snapToEdges)),
            ("DynamicGuides", flag(settings.dynamicGuides)),
            ("RulersVisible", flag(settings.rulersVisible)),
            ("IsolateActiveLayer", flag(settings.isolateActiveLayer)),
            ("OutlineMode", flag(settings.outlineMode)),
        ]
        if let guides = settings.guides, !guides.isEmpty {
            values.append(("Guides", guides.map { ($0.axis == .vertical ? "v" : "h") + F.number($0.position) }
                .joined(separator: " ")))
        }
        if !settings.showsGuides { values.append(("GuidesHidden", flag(true))) }
        let metadata = XMLNode("metadata")
        for (key, value) in values {
            metadata.add(XMLNode("inkpad:setting", ["key": key, "value": value]))
        }
        return metadata
    }

    private mutating func layerNode(_ layer: InkLayer) -> XMLNode {
        // An XML name: letters, digits and a few marks, not starting with a digit.
        var base = String(layer.name.unicodeScalars.map { scalar -> Character in
            scalar.properties.isAlphabetic || ("0"..."9").contains(scalar) || "-_.".unicodeScalars.contains(scalar)
                ? Character(scalar) : "_"
        })
        if base.unicodeScalars.first?.properties.isAlphabetic != true { base = "Layer_" + base }

        let node = XMLNode("g", ["id": uniqueID(base), "inkpad:layerName": layer.name])
        if !layer.visible { node["visibility"] = "hidden" }
        if layer.locked { node["inkpad:locked"] = "true" }
        if layer.opacity != 1 { node["opacity"] = F.number(layer.opacity) }
        if layer.blendMode != .normal {
            node["inkpad:blendMode"] = layer.blendMode.inkpadName
            node["style"] = "mix-blend-mode:\(layer.blendMode.svgName)"
        }
        node["inkpad:highlightColor"] = layer.highlightColor.hexString
        if layer.id == drawing.activeLayerID { node["inkpad:active"] = "true" }
        for element in layer.elements {
            if let child = elementNode(element) { node.add(child) }
        }
        return node
    }

    // MARK: Elements

    /// Walks the element bottom up with an explicit stack: groups and masks can
    /// nest deeply and exports may run on threads with small stacks. Each node is
    /// built from the finished nodes of its children or mask contents.
    private mutating func elementNode(_ root: Element) -> XMLNode? {
        struct Frame {
            let element: Element
            let inner: [Element]
            var built: [XMLNode] = []
            var next = 0

            init(_ source: Element, _ geometry: ElementGeometry) {
                element = source.effects == nil ? source : geometry.resolved(source)
                inner = element.children ?? element.style?.masked ?? []
            }
        }
        var stack = [Frame(root, effects)]
        while true {
            let top = stack.count - 1
            if stack[top].next < stack[top].inner.count {
                let child = stack[top].inner[stack[top].next]
                stack[top].next += 1
                stack.append(Frame(child, effects))
                continue
            }
            let frame = stack.removeLast()
            let node = node(for: frame.element, contents: frame.built)
            if stack.isEmpty { return node }
            if let node { stack[stack.count - 1].built.append(node) }
        }
    }

    private mutating func node(for element: Element, contents: [XMLNode]) -> XMLNode? {
        switch element.content {
        case .path(let path, let style):
            return shapeNode(element, contours: [path], compound: false, style: style, masked: contents)
        case .compoundPath(let paths, let style):
            return shapeNode(element, contours: paths, compound: true, style: style, masked: contents)
        case .text(let box, let style):
            return textNode(element, box: box, style: style, masked: contents)
        case .textOnPath(let path, let run, let style):
            return textPathNode(element, path: path, run: run, style: style, masked: contents)
        case .image(let id, let transform):
            guard let name = imageIDs[id] else { return nil }
            let node = XMLNode("use")
            addEffects(element, to: node)
            node["xlink:href"] = "#" + name
            node["transform"] = F.matrix(transform)
            return node
        case .group:
            let node = XMLNode("g", ["inkpad:group": "1"])
            addEffects(element, to: node)
            contents.forEach(node.add)
            return node
        case .replica(let replicator, _):
            let id = uniqueID("Source")
            let source = XMLNode("g", ["id": id, "inkpad:role": "source"])
            contents.forEach(source.add)
            let node = XMLNode("g", ["inkpad:replica": F.json(replicator)])
            addEffects(element, to: node)
            for transform in replicator.transforms.dropFirst().reversed() {
                node.add(XMLNode("use", ["xlink:href": "#" + id, "transform": F.matrix(transform)]))
            }
            node.add(source)
            return node
        }
    }

    private func addEffects(_ element: Element, to node: XMLNode) {
        node["opacity"] = F.number(element.opacity)
        if element.blendMode != .normal {
            node["inkpad:blendMode"] = element.blendMode.inkpadName
            node["style"] = "mix-blend-mode:\(element.blendMode.svgName)"
        }
        if let shadow = element.shadow {
            node["inkpad:shadowColor"] = shadow.color.hexString
            node["inkpad:shadowOpacity"] = F.number(shadow.color.alpha)
            node["inkpad:shadowRadius"] = F.number(shadow.radius)
            node["inkpad:shadowOffset"] = F.number(shadow.offset)
            node["inkpad:shadowAngle"] = F.number(shadow.angle)
        }
    }

    // MARK: Paint

    /// `toLocal` maps the document into the coordinates the element is written in.
    private mutating func addFill(_ style: Style, bounds: @autoclosure () -> Rect?, toLocal: Transform, to node: XMLNode) {
        switch style.fill {
        case nil:
            node["fill"] = "none"
        case .color(let color):
            node["fill"] = color.hexString
            if color.alpha != 1 { node["fill-opacity"] = F.number(color.alpha) }
        case .gradient(let gradient):
            let placement = style.fillTransform
                ?? FillTransform.default(for: bounds() ?? .zero, centered: gradient.kind == .radial)
            node["fill"] = "url(#\(addGradient(gradient, placement: placement, toLocal: toLocal)))"
        case .pattern(let use):
            let placement = style.fillTransform?.transform ?? .translation(bounds()?.origin ?? .zero)
            if let id = addPattern(use, placement: placement.concatenating(toLocal)) {
                node["fill"] = "url(#\(id))"
            } else {
                node["fill"] = "none"
            }
        }
        if style.fillRule == .evenOdd { node["fill-rule"] = "evenodd" }
    }

    private mutating func addGradient(_ gradient: InkGradient, placement: FillTransform, toLocal: Transform) -> String {
        let radial = gradient.kind == .radial
        let id = uniqueID(radial ? "RadialGradient" : "LinearGradient")
        let node = XMLNode(radial ? "radialGradient" : "linearGradient", ["id": id, "gradientUnits": "userSpaceOnUse"])
        node["gradientTransform"] = F.matrix(placement.transform.concatenating(toLocal))
        let start = placement.start, end = placement.end
        if radial {
            node["cx"] = F.number(start.x)
            node["cy"] = F.number(start.y)
            node["r"] = F.number(start.distance(to: end))
            // SVG only has a radius; this keeps the direction of the handle.
            node["inkpad:x2"] = F.number(end.x)
            node["inkpad:y2"] = F.number(end.y)
        } else {
            node["x1"] = F.number(start.x)
            node["y1"] = F.number(start.y)
            node["x2"] = F.number(end.x)
            node["y2"] = F.number(end.y)
        }
        for stop in gradient.stops {
            let child = XMLNode("stop", ["offset": F.number(stop.ratio), "stop-color": stop.color.hexString])
            if stop.color.alpha != 1 { child["stop-opacity"] = F.number(stop.color.alpha) }
            node.add(child)
        }
        definitions.add(node)
        return id
    }

    /// The artwork of a tile, written once.
    private mutating func addTile(_ pattern: PatternID) -> String? {
        guard let tile = drawing.patterns[pattern], !openTiles.contains(pattern) else { return nil }
        if let existing = tileIDs[pattern] { return existing }
        openTiles.insert(pattern)
        defer { openTiles.remove(pattern) }
        let id = uniqueID("Tile")
        let node = XMLNode("g", ["id": id, "inkpad:tileName": tile.name,
                                 "inkpad:width": F.number(tile.size.width),
                                 "inkpad:height": F.number(tile.size.height)])
        for element in tile.elements {
            if let child = elementNode(element) { node.add(child) }
        }
        definitions.add(node)
        tileIDs[pattern] = id
        return id
    }

    private mutating func addPattern(_ use: PatternFill, placement: Transform) -> String? {
        guard let tile = drawing.patterns[use.pattern], let tileID = addTile(use.pattern) else { return nil }

        let block = use.repeatingBlock(size: tile.size)
        let id = uniqueID("Pattern")
        let node = XMLNode("pattern", [
            "id": id,
            "patternUnits": "userSpaceOnUse",
            "width": F.number(block.period.width),
            "height": F.number(block.period.height),
            "patternTransform": F.matrix(placement),
            "inkpad:fill": F.json(use),
            "inkpad:tile": "#" + tileID,
        ])
        for cell in block.cells {
            let transform = use.cell(column: cell.column, row: cell.row, size: tile.size)
            node.add(XMLNode("use", ["xlink:href": "#" + tileID, "transform": F.matrix(transform)]))
        }
        definitions.add(node)
        return id
    }

    /// `scale` is how much the element's transform magnifies, which SVG would
    /// apply to the line width but LibrePath does not.
    private func addStroke(_ stroke: LineStyle?, scale: Double, to node: XMLNode) {
        guard let stroke else { return }
        node["stroke"] = stroke.color.hexString
        node["stroke-width"] = F.number(stroke.width / scale)
        if stroke.color.alpha != 1 { node["stroke-opacity"] = F.number(stroke.color.alpha) }
        switch stroke.cap {
        case .butt: break
        case .round: node["stroke-linecap"] = "round"
        case .square: node["stroke-linecap"] = "square"
        }
        switch stroke.join {
        case .miter: node["stroke-miterlimit"] = F.number(LineStyle.miterLimit)
        case .round: node["stroke-linejoin"] = "round"
        case .bevel: node["stroke-linejoin"] = "bevel"
        }
        guard !stroke.dash.isEmpty else { return }
        var visible = stroke.dash
        while let last = visible.last, last < 1 { visible.removeLast() }
        if !visible.isEmpty { node["stroke-dasharray"] = visible.map { F.number($0 / scale) }.joined(separator: ",") }
        // What a renderer needs differs from what the dash editor holds.
        if visible != stroke.dash { node["inkpad:dash"] = stroke.dash.map(F.number).joined(separator: ",") }
    }

    private func addArrowNames(_ stroke: LineStyle?, to node: XMLNode) {
        if let kind = stroke?.startArrow { node["inkpad:startArrow"] = kind.rawValue }
        if let kind = stroke?.endArrow { node["inkpad:endArrow"] = kind.rawValue }
    }

    // MARK: Shapes

    private mutating func shapeNode(_ element: Element, contours: [PathData], compound: Bool, style: Style,
                                    masked: [XMLNode]) -> XMLNode {
        let geometry = XMLNode("path", ["d": F.pathData(contours)])
        if compound { geometry["inkpad:compound"] = "1" }
        // Only a gradient or pattern without a placement of its own asks for them.
        var bounds: Rect? { Rect.union(contours.map(\.bounds)) }

        var shortened: [PathData] = []
        var arrows: [PathData] = []
        // Other programs get the finished outline of a stroke that SVG has no word for.
        let pieces = style.visibleStroke?.variablePieces(of: contours, tolerance: ElementGeometry.fineTolerance)
        // A tile that is being written itself cannot be its own brush.
        let brushTile = style.visibleStroke?.brush.flatMap { addTile($0.pattern) }
        let tiles = brushTile == nil ? nil : effects.brushed(element)
        if pieces == nil, tiles == nil, let stroke = style.visibleStroke?.painted, stroke.hasArrow {
            for contour in contours {
                let result = contour.arrowedStroke(stroke)
                shortened.append(result.path)
                arrows += result.arrows
            }
        }
        // Arrows that do not fit are not drawn; the style still remembers them.
        let drawsArrows = !arrows.isEmpty

        if style.masked == nil, !drawsArrows, pieces == nil, tiles == nil {
            addEffects(element, to: geometry)
            addFill(style, bounds: bounds, toLocal: .identity, to: geometry)
            addStroke(style.stroke, scale: 1, to: geometry)
            addArrowNames(style.stroke, to: geometry)
            return geometry
        }

        let group = XMLNode("g")
        addEffects(element, to: group)
        addArrowNames(style.stroke, to: group)

        var maskReference: String?
        if style.masked != nil {
            let id = uniqueID("Mask")
            geometry["id"] = id
            if style.fillRule == .evenOdd { geometry["clip-rule"] = "evenodd" }
            definitions.add(geometry)
            maskReference = "#" + id
            group["inkpad:mask"] = maskReference
            if style.fill != nil {
                let use = XMLNode("use", ["xlink:href": "#" + id, "inkpad:role": "fill", "stroke": "none"])
                addFill(style, bounds: bounds, toLocal: .identity, to: use)
                group.add(use)
            }
            addMaskedContents(masked, clippedBy: id, rule: style.fillRule, to: group)
        } else {
            // The arrowed stroke is shortened, so the real outline is kept here.
            group["inkpad:d"] = geometry["d"]
            if compound { group["inkpad:compound"] = "1" }
            if style.fill != nil {
                geometry["inkpad:role"] = "fill"
                addFill(style, bounds: bounds, toLocal: .identity, to: geometry)
                group.add(geometry)
            } else if style.fillRule == .evenOdd {
                group["fill-rule"] = "evenodd"
            }
        }

        if let tiles, let brushTile, let stroke = style.stroke {
            let strokeGroup = XMLNode("g", ["inkpad:role": "stroke", "inkpad:stroke": F.json(stroke),
                                            "inkpad:tile": "#" + brushTile])
            for tile in tiles.elements {
                if let child = elementNode(tile) { strokeGroup.add(child) }
            }
            group.add(strokeGroup)
        } else if let pieces, let stroke = style.stroke {
            let strokeGroup = XMLNode("g", ["inkpad:role": "stroke", "inkpad:stroke": F.json(stroke)])
            let area = XMLNode("path", ["d": F.pathData(pieces), "fill": stroke.color.hexString])
            if stroke.color.alpha != 1 { area["fill-opacity"] = F.number(stroke.color.alpha) }
            strokeGroup.add(area)
            group.add(strokeGroup)
        } else if drawsArrows, let stroke = style.stroke {
            // Opacity goes on the group so that line and heads do not overlap darker.
            let strokeGroup = XMLNode("g", ["inkpad:role": "stroke"])
            if stroke.color.alpha != 1 { strokeGroup["opacity"] = F.number(stroke.color.alpha) }
            let line = XMLNode("path", ["d": F.pathData(shortened), "fill": "none"])
            var opaque = stroke
            opaque.color = stroke.color.withAlpha(1)
            addStroke(opaque, scale: 1, to: line)
            strokeGroup.add(line)
            for arrow in arrows {
                strokeGroup.add(XMLNode("path", ["d": F.pathData(arrow), "fill": stroke.color.hexString]))
            }
            group.add(strokeGroup)
        } else if let maskReference, style.stroke != nil {
            let use = XMLNode("use", ["xlink:href": maskReference, "inkpad:role": "stroke", "fill": "none"])
            addStroke(style.stroke, scale: 1, to: use)
            group.add(use)
        }
        return group
    }

    private mutating func addMaskedContents(_ masked: [XMLNode], clippedBy id: String, rule: FillRule, to group: XMLNode) {
        let clipID = uniqueID("ClipPath")
        let clip = XMLNode("clipPath", ["id": clipID])
        let use = XMLNode("use", ["xlink:href": "#" + id, "overflow": "visible", "fill": "none"])
        if rule == .evenOdd { use["clip-rule"] = "evenodd" }
        clip.add(use)
        group.add(clip)

        let contents = XMLNode("g", ["clip-path": "url(#\(clipID))"])
        masked.forEach(contents.add)
        group.add(contents)
    }

    /// Glyph shapes that act as a mask: the text goes to `defs` without paint and
    /// is referred to for filling, clipping and stroking.
    private mutating func textMaskGroup(_ element: Element, text: XMLNode, style: Style, bounds: Rect?,
                                        toLocal: Transform, scale: Double, masked: [XMLNode]) -> XMLNode {
        let id = uniqueID("Text")
        text["id"] = id
        definitions.add(text)
        let group = XMLNode("g", ["inkpad:mask": "#" + id])
        addEffects(element, to: group)
        if style.fill != nil {
            let use = XMLNode("use", ["xlink:href": "#" + id, "inkpad:role": "fill", "stroke": "none"])
            addFill(style, bounds: bounds, toLocal: toLocal, to: use)
            group.add(use)
        }
        addMaskedContents(masked, clippedBy: id, rule: .nonZero, to: group)
        if style.stroke != nil {
            let use = XMLNode("use", ["xlink:href": "#" + id, "inkpad:role": "stroke", "fill": "none"])
            addStroke(style.stroke, scale: scale, to: use)
            addArrowNames(style.stroke, to: use)
            group.add(use)
        }
        return group
    }

    // MARK: Text

    private static func scale(of transform: Transform) -> Double {
        let s = abs(transform.determinant).squareRoot()
        return s > 1e-6 && s.isFinite ? s : 1
    }

    private static func quotedFontName(_ name: String) -> String {
        "'\(name.replacingOccurrences(of: "'", with: ""))'"
    }

    private mutating func textNode(_ element: Element, box: TextBox, style: Style, masked: [XMLNode]) -> XMLNode {
        let anchor: String
        let x: Double
        switch box.alignment {
        case .left: (anchor, x) = ("start", 0)
        case .center: (anchor, x) = ("middle", box.width / 2)
        case .right: (anchor, x) = ("end", box.width)
        }
        let node = XMLNode("text", [
            "x": "0",
            "y": "0",
            "transform": F.matrix(box.transform),
            "font-family": Self.quotedFontName(box.fontName),
            "font-size": F.number(box.fontSize),
            "text-anchor": anchor,
            "inkpad:width": F.number(box.width),
            "inkpad:text": box.text,
            "xml:space": "preserve",
        ])
        let metrics = TextMetrics(engine: textEngine, fontName: box.fontName, fontSize: box.fontSize)
        for line in metrics.lines(of: box) where !line.text.isEmpty {
            let span = XMLNode("tspan", ["x": F.number(x), "y": F.number(line.baseline)])
            span.text = line.text
            node.add(span)
        }

        let bounds = { [textEngine] in box.transform.apply(Rect(origin: .zero, size: textEngine.layout(box).naturalSize)) }
        let toLocal = box.transform.inverted() ?? .identity
        let scale = Self.scale(of: box.transform)
        if style.masked != nil {
            return textMaskGroup(element, text: node, style: style,
                                 bounds: style.fill?.gradient == nil && style.fill?.pattern == nil ? nil : bounds(),
                                 toLocal: toLocal, scale: scale, masked: masked)
        }
        addEffects(element, to: node)
        addFill(style, bounds: bounds(), toLocal: toLocal, to: node)
        addStroke(style.stroke, scale: scale, to: node)
        addArrowNames(style.stroke, to: node)
        return node
    }

    private mutating func textPathNode(_ element: Element, path: PathData, run: TextRun, style: Style,
                                       masked: [XMLNode]) -> XMLNode {
        // The path is stored in document space, but SVG places it in the text's
        // coordinates, so it is written with the inverse transform.
        let inverse = run.transform.inverted()
        let transform = inverse == nil ? .identity : run.transform
        let toLocal = inverse ?? .identity
        let scale = Self.scale(of: transform)

        let pathID = uniqueID("TextPath")
        definitions.add(XMLNode("path", ["id": pathID, "d": F.pathData(path), "transform": F.matrix(toLocal)]))

        let text = XMLNode("text", [
            "transform": F.matrix(transform),
            "font-family": Self.quotedFontName(run.fontName),
            "font-size": F.number(run.fontSize),
            "xml:space": "preserve",
        ])
        let textPath = XMLNode("textPath", [
            "xlink:href": "#" + pathID,
            "method": "align",
            "startOffset": F.number(run.startOffset / scale),
            "inkpad:text": run.text,
        ])
        textPath.text = run.text
        text.add(textPath)

        let bounds = { [textEngine] in textEngine.layout(run, along: path).glyphBounds }
        if style.masked != nil {
            return textMaskGroup(element, text: text, style: style,
                                 bounds: style.fill?.gradient == nil && style.fill?.pattern == nil ? nil : bounds(),
                                 toLocal: toLocal, scale: scale, masked: masked)
        }
        addEffects(element, to: text)
        addFill(style, bounds: bounds(), toLocal: toLocal, to: text)
        addStroke(style.stroke, scale: scale, to: text)
        addArrowNames(style.stroke, to: text)
        return text
    }
}
