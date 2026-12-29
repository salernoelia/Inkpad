import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

public enum SVGImportError: Error, Equatable, Sendable {
    /// The data is not an SVG document. Compressed SVGZ must be inflated first.
    case notSVG
    case malformedXML(String)
    /// Nesting, element count or expansion of references exceeds the limits.
    case tooComplex
}

/// An XML element with `style` declarations folded into its attributes.
final class SVGNode {
    enum Content {
        case node(SVGNode)
        case text(String)
    }

    let name: String
    let attributes: [String: String]
    var contents: [Content] = []

    init(name: String, attributes: [String: String]) {
        self.name = name
        self.attributes = attributes
    }

    subscript(_ key: String) -> String? { attributes[key] }

    /// Bytes reread each time the node is converted again. Path geometry and
    /// embedded images are decoded once and kept, so they do not count.
    private(set) lazy var weight: Int = attributes.reduce(64) {
        $1.key == "d" || $1.key == "points" || $1.value.hasPrefix("data:") ? $0 : $0 + $1.value.utf8.count
    } + contents.reduce(0) {
        if case .text(let s) = $1 { $0 + s.utf8.count } else { $0 }
    }

    var children: [SVGNode] {
        contents.compactMap {
            if case .node(let n) = $0 { n } else { nil }
        }
    }

    /// The target of `href` or `xlink:href`.
    var link: String? { attributes["xlink:href"] ?? attributes["href"] }

    /// The identifier of a same-document reference such as `#name`.
    var linkedID: String? {
        guard let link = link?.trimmingCharacters(in: .whitespacesAndNewlines), link.hasPrefix("#") else { return nil }
        return String(link.dropFirst())
    }
}

/// The parsed tree with its identifier index.
final class SVGDocument {
    static let maximumDepth = 200
    static let maximumNodes = 400_000
    static let maximumCharacters = 200_000_000

    let root: SVGNode
    let ids: [String: SVGNode]
    /// `inkpad:setting` and `inkpad:thumbnail`, wherever they appear.
    let settings: [(key: String, value: String)]
    let thumbnail: String?

    init(data: Data) throws {
        let builder = SVGTreeBuilder()
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = false
        parser.shouldResolveExternalEntities = false
        parser.delegate = builder
        let succeeded = parser.parse()
        if builder.exceededLimits { throw SVGImportError.tooComplex }
        guard let root = builder.root, root.name == "svg" else { throw SVGImportError.notSVG }
        guard succeeded else {
            throw SVGImportError.malformedXML(parser.parserError.map { String(describing: $0) } ?? "parse error")
        }
        self.root = root
        ids = builder.ids
        settings = builder.settings
        thumbnail = builder.thumbnail
    }
}

private final class SVGTreeBuilder: NSObject, XMLParserDelegate {
    var root: SVGNode?
    var ids: [String: SVGNode] = [:]
    var settings: [(key: String, value: String)] = []
    var thumbnail: String?
    var exceededLimits = false

    private var stack: [SVGNode] = []
    private var pendingText = ""
    private var nodeCount = 0
    private var characterCount = 0

    private func abort(_ parser: XMLParser) {
        exceededLimits = true
        parser.abortParsing()
    }

    private func flushText() {
        guard !pendingText.isEmpty else { return }
        stack.last?.contents.append(.text(pendingText))
        pendingText = ""
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        guard !exceededLimits else { return }
        flushText()
        nodeCount += 1
        characterCount += attributeDict.reduce(0) { $0 + $1.value.utf8.count }
        guard stack.count < SVGDocument.maximumDepth, nodeCount <= SVGDocument.maximumNodes,
              characterCount <= SVGDocument.maximumCharacters else {
            abort(parser)
            return
        }

        let name = elementName.hasPrefix("svg:") ? String(elementName.dropFirst(4)) : elementName
        var attributes = attributeDict
        if let style = attributeDict["style"] {
            attributes.merge(SVGValues.declarations(style)) { _, fromStyle in fromStyle }
        }
        let node = SVGNode(name: name, attributes: attributes)

        if let parent = stack.last {
            parent.contents.append(.node(node))
        } else if root == nil {
            root = node
        }
        stack.append(node)

        if let id = attributeDict["id"] ?? attributeDict["xml:id"], ids[id] == nil { ids[id] = node }
        if name == "inkpad:setting", let key = attributes["key"], let value = attributes["value"] {
            settings.append((key, value))
        }
        if name == "inkpad:thumbnail", thumbnail == nil { thumbnail = node.link }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        flushText()
        _ = stack.popLast()
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        append(string, parser)
    }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        append(String(decoding: CDATABlock, as: UTF8.self), parser)
    }

    private func append(_ string: String, _ parser: XMLParser) {
        guard !exceededLimits else { return }
        characterCount += string.utf8.count
        guard characterCount <= SVGDocument.maximumCharacters else {
            abort(parser)
            return
        }
        // Only text elements care about characters.
        guard let name = stack.last?.name, ["text", "tspan", "textPath", "tref", "a"].contains(name) else { return }
        pendingText += string
    }
}
