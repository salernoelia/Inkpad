import Foundation
import InkGeometry
import InkModel

/// One element as stored in a file. Containers do not nest in the JSON: a record
/// is followed by the records of its children and then by those of its mask
/// contents, so that neither side recurses however deep the groups go.
struct ElementRecord: Codable {
    enum Kind: String, Codable {
        case path, compoundPath, text, textOnPath, image, group, replica
    }

    var id: UInt64
    var type: Kind
    var opacity: Double
    var blendMode: InkBlendMode
    var shadow: DropShadow?
    var effects: EffectStack?
    var path: WirePath?
    var paths: [WirePath]?
    /// Never carries mask contents; see `maskedCount`.
    var style: Style?
    var text: TextBox?
    var run: TextRun?
    var image: ImageID?
    var transform: Transform?
    var childCount: Int?
    var replicator: Replicator?
    /// Present, possibly zero, when the shape is a mask.
    var maskedCount: Int?
}

enum ElementRecords {
    /// The model's own traversals recurse, so depth is still bounded.
    static let maximumDepth = 128

    struct Malformed: Error {
        var reason: String
    }

    /// Preorder records for `elements` and everything inside them.
    static func flatten(_ elements: [Element]) throws -> [ElementRecord] {
        var result: [ElementRecord] = []
        var stack: [(element: Element, depth: Int)] = elements.reversed().map { ($0, 1) }
        while let (element, depth) = stack.popLast() {
            guard depth <= maximumDepth else { throw Malformed(reason: "groups are nested too deeply") }
            var record = ElementRecord(id: element.id.raw, type: .group, opacity: element.opacity,
                                       blendMode: element.blendMode, shadow: element.shadow,
                                       effects: element.effects)
            switch element.content {
            case .path(let path, _):
                record.type = .path
                record.path = WirePath(path)
            case .compoundPath(let paths, _):
                record.type = .compoundPath
                record.paths = paths.map(WirePath.init)
            case .text(let box, _):
                record.type = .text
                record.text = box
            case .textOnPath(let path, let run, _):
                record.type = .textOnPath
                record.path = WirePath(path)
                record.run = run
            case .image(let image, let transform):
                record.type = .image
                record.image = image
                record.transform = transform
            case .group(let children):
                record.childCount = children.count
            case .replica(let replicator, let children):
                record.type = .replica
                record.replicator = replicator
                record.childCount = children.count
            }
            var masked: [Element] = []
            if var style = element.style {
                if let contents = style.masked {
                    record.maskedCount = contents.count
                    masked = contents
                    style.masked = nil
                }
                record.style = style
            }
            result.append(record)
            for child in masked.reversed() { stack.append((child, depth + 1)) }
            for child in (element.children ?? []).reversed() { stack.append((child, depth + 1)) }
        }
        return result
    }

    /// Reverses `flatten`, bringing every value into range on the way.
    static func build(_ records: [ElementRecord]) throws -> [Element] {
        struct Open {
            var record: ElementRecord
            var children: [Element] = []
            var masked: [Element] = []
            var complete: Bool {
                children.count == (record.childCount ?? 0) && masked.count == (record.maskedCount ?? 0)
            }
        }
        var roots: [Element] = []
        var open: [Open] = []
        for record in records {
            guard (record.childCount ?? 0) >= 0, (record.maskedCount ?? 0) >= 0 else {
                throw Malformed(reason: "negative count")
            }
            guard open.count < maximumDepth else { throw Malformed(reason: "groups are nested too deeply") }
            open.append(Open(record: record))
            while let last = open.last, last.complete {
                open.removeLast()
                let element = try element(last.record, children: last.children, masked: last.masked)
                if open.isEmpty {
                    roots.append(element)
                } else if open[open.count - 1].children.count < (open[open.count - 1].record.childCount ?? 0) {
                    open[open.count - 1].children.append(element)
                } else {
                    open[open.count - 1].masked.append(element)
                }
            }
        }
        guard open.isEmpty else { throw Malformed(reason: "element list ends early") }
        return roots
    }

    private static func element(_ record: ElementRecord, children: [Element], masked: [Element]) throws -> Element {
        func required<T>(_ value: T?) throws -> T {
            guard let value else { throw Malformed(reason: "incomplete \(record.type.rawValue) element") }
            return value
        }
        func style() throws -> Style {
            var style = ModelSanitizer.style(try required(record.style))
            style.masked = record.maskedCount == nil ? nil : masked
            return style
        }
        if record.type != .group, record.type != .replica, record.childCount != nil { throw Malformed(reason: "children outside a group") }
        if record.style == nil, record.maskedCount != nil { throw Malformed(reason: "mask contents without a style") }

        let content: Element.Content
        switch record.type {
        case .path:
            content = .path(ModelSanitizer.path(try required(record.path).path), try style())
        case .compoundPath:
            content = .compoundPath(try required(record.paths).map { ModelSanitizer.path($0.path) }, try style())
        case .text:
            content = .text(ModelSanitizer.box(try required(record.text)), try style())
        case .textOnPath:
            content = .textOnPath(ModelSanitizer.path(try required(record.path).path),
                                  ModelSanitizer.run(try required(record.run)), try style())
        case .image:
            content = .image(try required(record.image), ModelSanitizer.transform(try required(record.transform)))
        case .group:
            content = .group(children)
        case .replica:
            content = .replica(ModelSanitizer.replicator(try required(record.replicator)), children)
        }
        return Element(id: ElementID(record.id), content: content,
                       opacity: min(1, max(0, ModelSanitizer.number(record.opacity, fallback: 1))),
                       blendMode: record.blendMode, shadow: record.shadow.map(ModelSanitizer.shadow),
                       effects: record.effects.flatMap(ModelSanitizer.effects))
    }
}

/// A pattern tile as stored in a file.
struct PatternRecord: Codable {
    var id: PatternID
    var name: String
    var width: Double
    var height: Double
    var elements: [ElementRecord]
}

extension ElementRecords {
    static func flatten(_ tiles: [PatternID: PatternTile]) throws -> [PatternRecord] {
        try tiles.sorted { $0.key < $1.key }.map { id, tile in
            PatternRecord(id: id, name: tile.name, width: tile.size.width, height: tile.size.height,
                          elements: try flatten(tile.elements))
        }
    }

    static func build(_ records: [PatternRecord]) throws -> [PatternID: PatternTile] {
        var result: [PatternID: PatternTile] = [:]
        for record in records.prefix(ModelSanitizer.maximumTiles) {
            let size = Size2(max(1, ModelSanitizer.size(record.width)), max(1, ModelSanitizer.size(record.height)))
            result[record.id] = PatternTile(name: record.name, elements: try build(record.elements), size: size)
        }
        return ModelSanitizer.acyclic(result)
    }
}
