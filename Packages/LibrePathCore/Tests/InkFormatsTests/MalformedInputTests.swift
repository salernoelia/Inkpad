import Foundation
import InkFormats
import InkGeometry
import InkModel
import Testing

private let importer = SVGImporter(textEngine: PlaceholderTextLayoutEngine())

private func error(for data: Data) -> SVGImportError? {
    do {
        _ = try importer.importDrawing(from: data)
        return nil
    } catch {
        return error as? SVGImportError
    }
}

@Suite struct MalformedInputTests {
    @Test(arguments: ["", "hello", "<html><body/></html>", "{\"a\":1}", "<?xml version=\"1.0\"?><drawing/>"])
    func otherDataIsNotSVG(_ source: String) {
        #expect(error(for: Data(source.utf8)) == .notSVG)
    }

    @Test func compressedDataIsNotSVG() {
        #expect(error(for: Data([0x1F, 0x8B, 0x08, 0, 0, 0, 0, 0])) == .notSVG)
    }

    @Test(arguments: ["<svg><g>", "<svg><path d='M0 0'/>", "<svg></g></svg>", "<svg><path d=M0/></svg>"])
    func brokenXMLIsReported(_ source: String) {
        guard case .malformedXML = error(for: Data(source.utf8)) else {
            Issue.record("expected malformedXML for \(source)")
            return
        }
    }

    @Test(arguments: [
        ##"<g id="a"><use xlink:href="#a"/></g>"##,
        ##"<use id="a" xlink:href="#a"/>"##,
        ##"<use id="a" xlink:href="#b"/><use id="b" xlink:href="#a"/>"##,
        ##"<symbol id="s"><use xlink:href="#s"/></symbol><use xlink:href="#s"/>"##,
        ##"<clipPath id="c"><rect width="1" height="1" clip-path="url(#c)"/></clipPath><rect width="9" height="9" clip-path="url(#c)"/>"##,
        ##"<g id="m" inkpad:mask="#m"><g clip-path="url(#x)"/></g>"##,
        ##"<g inkpad:mask="#m"><g clip-path="url(#x)"><g id="m" inkpad:mask="#m"/></g><use xlink:href="#m" fill="red"/></g>"##,
        ##"<linearGradient id="a" xlink:href="#b"/><linearGradient id="b" xlink:href="#a"/><rect width="1" height="1" fill="url(#a)"/>"##,
        ##"<text id="t"><textPath xlink:href="#t">x</textPath></text>"##,
        ##"<text><tref id="r" xlink:href="#r"/></text>"##,
    ])
    func referenceCyclesEnd(_ body: String) throws {
        _ = try importSVG(body)
    }

    @Test func exponentialReferencesAreRefused() {
        var body = #"<defs><rect id="n0" width="1" height="1"/>"#
        for level in 1...12 {
            let uses = String(repeating: "<use xlink:href=\"#n\(level - 1)\"/>", count: 10)
            body += "<g id=\"n\(level)\">\(uses)</g>"
        }
        body += ##"</defs><use xlink:href="#n12"/>"##
        #expect(throws: SVGImportError.tooComplex) { try importSVG(body) }
    }

    @Test(arguments: [65, 195, 5000, 100_000])
    func deepNestingIsRefused(depth: Int) {
        let body = String(repeating: "<g>", count: depth) + #"<path d="M0 0H1"/>"# + String(repeating: "</g>", count: depth)
        #expect(error(for: Data("<svg>\(body)</svg>".utf8)) != nil)
    }

    @Test func reasonableNestingIsKept() throws {
        let depth = 60
        let body = String(repeating: "<g><path d='M0 0H1'/>", count: depth) + String(repeating: "</g>", count: depth)
        var element = try #require(try elements(body).first)
        var levels = 1
        while let child = element.children?.last {
            element = child
            levels += 1
        }
        #expect(levels == depth)
    }

    /// Every construct that makes the importer recurse, far past its limit and on
    /// the small stacks tests run on.
    @Test(arguments: ["svg", "switch", "a", "mask", "clip", "tspan", "clipchain", "clipuse", "textpath"], [63, 150])
    func deepRecursionNeverOverflows(construct: String, depth: Int) {
        func nest(_ open: String, _ close: String, _ leaf: String = "<path d='M0 0H1'/>") -> String {
            String(repeating: open, count: depth) + leaf + String(repeating: close, count: depth)
        }
        func chain(_ part: (Int) -> String) -> String { (0..<depth).map(part).joined() }
        let body = switch construct {
        case "svg": nest("<svg>", "</svg>")
        case "switch": nest("<switch>", "</switch>")
        case "a": nest("<a>", "</a>")
        case "mask": nest("<g inkpad:mask='#z'><g clip-path='url(#z)'>", "</g></g>")
        case "clip": nest("<g clip-path='url(#c)'>", "</g>") + "<clipPath id='c'><rect width='1' height='1'/></clipPath>"
        case "tspan": "<text>" + nest("<tspan>", "</tspan>", "x") + "</text>"
        case "clipchain":
            chain { "<clipPath id='c\($0)'><rect width='1' height='1' clip-path='url(#c\($0 + 1))'/></clipPath>" }
                + "<rect width='1' height='1' clip-path='url(#c0)'/>"
        case "clipuse":
            chain { "<clipPath id='c\($0)'><use href='#r\($0)'/></clipPath><rect id='r\($0)' width='1' height='1' clip-path='url(#c\($0 + 1))'/>" }
        default: chain { "<text id='t\($0)'><textPath href='#t\($0 + 1)'>x</textPath></text>" }
        }
        do {
            _ = try importSVG(body)
        } catch {
            #expect(error as? SVGImportError == .tooComplex)
        }
    }

    /// The deepest drawings the native format holds can still be exported.
    @Test(arguments: [false, true])
    func exportingDeeplyNestedDrawings(masked: Bool) {
        let line = PathData.line(from: .zero, to: Vec2(1, 1))
        var element = Element(content: .path(line, Style()))
        for _ in 0..<127 {
            element = masked ? Element(content: .path(line, Style(masked: [element])))
                : Element(content: .group([element]))
        }
        var drawing = Drawing(size: Size2(100, 100))
        drawing.append(element)
        let svg = SVGExporter(textEngine: PlaceholderTextLayoutEngine()).export(drawing)
        #expect(error(for: svg) == .tooComplex)
    }

    @Test func deepReferenceChainsAreRefused() {
        var body = #"<defs><rect id="n0" width="1" height="1"/>"#
        for level in 1...500 { body += "<use id=\"n\(level)\" xlink:href=\"#n\(level - 1)\"/>" }
        body += ##"</defs><use xlink:href="#n500"/>"##
        #expect(throws: SVGImportError.tooComplex) { try importSVG(body) }
    }

    @Test(arguments: ["NaN", "inf", "-inf", "1e999", "1e300", "-1e300", "", "abc", "%", "1e"])
    func unusableNumbersNeverReachTheModel(_ value: String) throws {
        let result = try importSVG("""
            <rect x="\(value)" y="\(value)" width="\(value)" height="\(value)" rx="\(value)" stroke="red" \
            stroke-width="\(value)" stroke-dasharray="\(value)" opacity="\(value)" transform="translate(\(value))"/>
            <circle cx="1" cy="1" r="\(value)"/>
            <path d="M0 0 L\(value) 1" transform="scale(\(value))"/>
            <text x="\(value)" y="1" dx="\(value)" rotate="\(value)" font-size="\(value)">t</text>
            <linearGradient id="g" x1="\(value)"><stop offset="\(value)" stop-color="red"/></linearGradient>
            <path d="M0 0H1V1Z" fill="url(#g)" inkpad:shadowColor="red" inkpad:shadowRadius="\(value)"/>
            <polygon points="0 0 \(value) 1 2 2"/>
            <g inkpad:mask="#nothing" inkpad:d="\(value)"/>
            """, attributes: "width=\"\(value)\" height=\"\(value)\" viewBox=\"0 0 \(value) \(value)\"")
        let drawing = result.drawing
        #expect(drawing.size.width >= Drawing.minimumDimension && drawing.size.width <= Drawing.maximumDimension)
        // Anything non-finite makes this throw.
        _ = try JSONEncoder().encode(drawing.layers)
    }

    /// Each of these is small on disk but expensive if every reference rereads it.
    @Test(arguments: [
        "<polygon id=\"big\" points=\"\(String(repeating: "1 2 ", count: 100_000))\"/>",
        "<text id=\"big\">\(String(repeating: "word ", count: 4_000))</text>",
        "<rect id=\"big\" width=\"1\" height=\"1\" transform=\"\(String(repeating: "scale(1)", count: 100_000))\"/>",
    ])
    func repeatedReferencesToLargeContentAreBounded(definition: String) {
        let uses = String(repeating: "<use xlink:href=\"#big\"/>", count: 2_000)
        #expect(throws: SVGImportError.tooComplex) { try importSVG("<defs>\(definition)</defs>" + uses) }
    }

    /// Repeating an image or a path costs little, so it stays allowed.
    @Test func manyCopiesOfLargeContentAreKept() throws {
        let png = SampleImage.png.base64EncodedString()
        let padding = String(repeating: " ", count: 1_000_000)
        let body = "<defs><image id=\"i\" width=\"2\" height=\"3\" xlink:href=\"data:image/png;base64,\(png)\(padding)\"/></defs>"
            + String(repeating: "<use xlink:href=\"#i\"/>", count: 500)
        #expect(try elements(body).count == 500)
    }

    @Test func manyStyleCommentsAreHandledQuickly() throws {
        let style = String(repeating: "/**/", count: 100_000) + "fill:#ff0000/* x:y; */;stroke:none"
        let all = try elements("<path d=\"M0 0H1\" style=\"\(style)\"/>")
        #expect(all.first?.style?.fill == .color(rgb(255, 0, 0)))
    }

    @Test func entityExpansionTerminates() {
        var doctype = "<!DOCTYPE svg [<!ENTITY a0 \"xxxxxxxxxx\">"
        for i in 1...9 {
            doctype += "<!ENTITY a\(i) \"" + String(repeating: "&a\(i - 1);", count: 10) + "\">"
        }
        doctype += "]>"
        let svg = doctype + "<svg><text>&a9;</text></svg>"
        _ = try? importer.importDrawing(from: Data(svg.utf8))
    }

    /// Damaged files must produce a drawing or an error, never a crash.
    @Test(arguments: ["mask", "text", "textpath", "arrowheads", "groups", "image"])
    func damagedFiles(name: String) throws {
        let original = try Data(contentsOf: Goldens.directory.appendingPathComponent(name + ".svg"))
        var generator = SplitMix(seed: 42)
        let replacements = Array(#"<>"'/=#()-+.e0 9%;:"#.utf8)
        // Skip the thumbnail so that mutations hit the drawing.
        let text = String(decoding: original, as: UTF8.self)
        let start = text.range(of: "<defs")?.lowerBound.utf16Offset(in: text) ?? 0
        let head = text.range(of: "<metadata>")?.lowerBound.utf16Offset(in: text) ?? 0
        let bytes = Array(original[..<head]) + Array(original[start...])
        for _ in 0..<400 {
            var damaged = bytes
            for _ in 0..<Int.random(in: 1...4, using: &generator) {
                let at = Int.random(in: (head..<damaged.count), using: &generator)
                switch Int.random(in: 0..<4, using: &generator) {
                case 0: damaged[at] = replacements.randomElement(using: &generator)!
                case 1: damaged.remove(at: at)
                case 2: damaged.insert(replacements.randomElement(using: &generator)!, at: at)
                default:
                    let length = min(damaged.count - at, Int.random(in: 1...40, using: &generator))
                    damaged.insert(contentsOf: damaged[at..<at + length], at: at)
                }
            }
            _ = try? importer.importDrawing(from: Data(damaged))
        }
    }
}

private struct SplitMix: RandomNumberGenerator {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}
