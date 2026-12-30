import Foundation
@testable import InkFormats
import InkGeometry
import InkModel
import Testing

/// The hand written readers and writers against the general code they replace.
private struct Random: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

private let awkward: [Double] = [
    0, -0.0, 1, -1, 0.5, -2.5, 100, 1e-4, 1e-5, -1.5e-7, 9.999999999e-10, 1e-9, -1e-10, 1e-300, 5e-324,
    2.2250738585072014e-308, 1e14, 1e15, -1e15, 1e15 + 0.5, 9_007_199_254_740_992, 1e16, 1e21, 1e300,
    .greatestFiniteMagnitude, .infinity, -.infinity, .nan, .pi, 1.0 / 3, 0.1 + 0.2, 123456789.5, 123456788.5,
    999999999.5, 99999999.95, 0.000099999999995, 1234567.894999999, -0.00001234567895,
]

private func numbers(_ count: Int) -> [Double] {
    var random = Random(state: 7)
    var result = awkward
    for exponent in -12...18 {
        let power = pow(10, Double(exponent))
        result += [power, power.nextUp, power.nextDown, -power, power * 0.9999999995, power * 9.999999995]
    }
    for _ in 0..<count {
        result.append(Double(bitPattern: random.next()))
        result.append(Double.random(in: -2000...2000, using: &random))
        result.append(Double.random(in: -1e-3...1e-3, using: &random))
        result.append(Double.random(in: -2e15...2e15, using: &random))
        // Next to and on the halfway cases of nine digits.
        let half = (Double(Int.random(in: 100_000_000..<1_000_000_000, using: &random)) + 0.5)
            * pow(10, Double(Int.random(in: -17...6, using: &random)))
        result += [half, half.nextUp, half.nextDown]
        result.append(Double(Int.random(in: -1_000_000...1_000_000, using: &random)) / 1024)
    }
    return result
}

private func awkwardDrawing() -> Drawing {
    var random = Random(state: 11)
    let values = numbers(200)
    func value() -> Double { values.randomElement(using: &random)! }
    func point() -> Vec2 { Vec2(value(), value()) }
    func path(_ count: Int) -> PathData {
        PathData(nodes: (0..<count).map { _ in BezierNode(inPoint: point(), anchor: point(), outPoint: point()) },
                 closed: count % 2 == 0)
    }
    var drawing = Drawing(size: Size2(200, 100))
    drawing.append(Element(content: .path(path(0), Style(fill: .color(.red)))))
    drawing.append(Element(content: .path(path(40), Style(fill: .color(.red)))))
    drawing.append(Element(content: .compoundPath([path(3), path(0), path(500)], Style(fill: .color(.red)))))
    drawing.append(Element(content: .compoundPath([], Style())))
    for _ in 0..<100 { drawing.append(Element(content: .path(path(5), Style()))) }
    // Text that looks like the things the readers and writers search for.
    let trap = #""nodes":[{"anchor" ~nodes-1- \"nodes\":[] } ]"#
    drawing.append(Element(content: .text(TextBox(text: trap, width: 500), Style())))
    drawing.append(Element(content: .textOnPath(path(4), TextRun(text: "nodes"), Style())))
    return drawing
}

/// What a probe of the node arrays reads, as bit patterns so that -0 and NaN count.
private struct Probe: Decodable {
    var path: WirePath
    var bits: [UInt64] {
        path.path.nodes.flatMap { [$0.anchor, $0.inPoint, $0.outPoint].flatMap { [$0.x.bitPattern, $0.y.bitPattern] } }
    }
}

private func probe(_ x: String, _ y: String = "2") -> Data {
    let point = "{\"x\":\(x),\"y\":\(y)}"
    return Data("{\"path\":{\"closed\":true,\"nodes\":[{\"anchor\":\(point),\"inPoint\":\(point),\"outPoint\":\(point)}]}}".utf8)
}

/// The fast reader with its fallback gives what JSONDecoder alone gives.
private func expectSameReading(_ data: Data, sourceLocation: SourceLocation = #_sourceLocation) {
    let text = Comment(rawValue: String(decoding: data.prefix(200), as: UTF8.self))
    let slow = try? ArchiveJSON.decoder().decode(Probe.self, from: data)
    if let fast = NodeArrays.decode(Probe.self, from: data) {
        #expect(fast.bits == slow?.bits, text, sourceLocation: sourceLocation)
        #expect(fast.path.path.closed == slow?.path.path.closed, text, sourceLocation: sourceLocation)
    }
}

private func outcome<T>(_ body: () throws -> T) -> String {
    do {
        return "\(try body())"
    } catch {
        // Foundation prints the details of an underlying error in any order.
        let text = "error: \(error)"
        return text.range(of: "UserInfo=").map { String(text[..<$0.lowerBound]) } ?? text
    }
}

@Suite struct FastPathTests {
    @Test func nodeNumbersAreWrittenAsFoundationWritesThem() throws {
        #expect(NodeArrays.formatsLikeFoundation)
        let values = numbers(20_000)
        var fast: [UInt8] = [UInt8(ascii: "[")]
        for (index, value) in values.enumerated() {
            if index > 0 { fast.append(UInt8(ascii: ",")) }
            NodeArrays.append(value, to: &fast)
        }
        fast.append(UInt8(ascii: "]"))
        #expect(Data(fast) == (try ArchiveJSON.encoder().encode(values)))
    }

    @Test func nodeNumbersAreReadAsFoundationReadsThem() {
        let values = numbers(3_000)
        for value in values {
            var text: [UInt8] = []
            NodeArrays.append(value, to: &text)
            expectSameReading(probe(String(decoding: text, as: UTF8.self)))
        }
        // What this app writes is read without falling back.
        for value in values where value.isNormal || !value.isFinite || value == 0 {
            var text: [UInt8] = []
            NodeArrays.append(value, to: &text)
            #expect(NodeArrays.decode(Probe.self, from: probe(String(decoding: text, as: UTF8.self))) != nil, "\(value)")
        }
    }

    @Test(arguments: [
        "-0", "-0.0", "0e5", "1E5", "1e+05", "1e-05", "1.50", "100000000000000000000", "12345678901234567890",
        "0.000000000000000000000000000001", "3.14159265358979323846264338327950288", "1.7976931348623157e308",
        "1e400", "-1e400", "1e-400", "4.9e-324", "01", "1.", ".5", "+1", "1e", "0x10", "inf", "NaN", "null",
        "0e+5", "-0e-5", "0.0e+5", "1.5E+3", "1e0005", "1e+0005", "2e-00", "-01", "00", "0.5e+1",
        "\"inf\"", "\"-inf\"", "\"nan\"", "\"Infinity\"", "\"1\"", "true", "1 ", " 1", "{}", "[1]", "",
    ])
    func unusualNumbers(_ literal: String) {
        expectSameReading(probe(literal))
        expectSameReading(probe("1", literal))
    }

    /// Every short literal made of the characters numbers are made of.
    @Test func shortLiteralsReadTheSame() {
        let alphabet = Array("019.+-eE")
        var literals = [""]
        for _ in 0..<5 {
            literals = literals.flatMap { start in alphabet.map { start + String($0) } }
            for literal in literals { expectSameReading(probe(literal)) }
        }
    }

    @Test func archivesAreTheSameBothWays() throws {
        for drawing in [awkwardDrawing(), SampleDrawing.make()] {
            let fast = try DrawingArchive(drawing: drawing, thumbnail: nil, fast: true)
            let slow = try DrawingArchive(drawing: drawing, thumbnail: nil, fast: false)
            #expect(fast == slow)
            #expect(NodeArrays.reduce(slow.entries["drawing.json"]!) != nil)
            let quick = try slow.readDrawing(fast: true)
            let plain = try slow.readDrawing(fast: false)
            // Compared as written, because NaN is not equal to itself.
            #expect(try DrawingArchive(drawing: quick, thumbnail: nil, fast: false)
                    == DrawingArchive(drawing: plain, thumbnail: nil, fast: false))
        }
        let sample = try DrawingArchive(drawing: SampleDrawing.make())
        #expect(try sample.readDrawing(fast: true) == sample.readDrawing(fast: false))
    }

    @Test func fragmentsAreTheSameBothWays() throws {
        for drawing in [awkwardDrawing(), SampleDrawing.make()] {
            let fragment = ElementFragment(elements: drawing.layers.flatMap(\.elements), from: drawing)
            let data = try fragment.encoded(fast: true)
            #expect(try data == fragment.encoded(fast: false))
            let quick = try ElementFragment(data: data, fast: true)
            let plain = try ElementFragment(data: data, fast: false)
            #expect(try quick.encoded(fast: false) == plain.encoded(fast: false))
        }
    }

    /// Every truncation and many single byte changes read the same, or fail
    /// with the same error.
    @Test func damagedInputReadsTheSameBothWays() throws {
        var drawing = Drawing(size: Size2(10, 10))
        drawing.append(Element(content: .path(PathData(points: [Vec2(0.25, -1), Vec2(1e-7, 3)]), Style())))
        drawing.append(Element(content: .text(TextBox(text: "a \"nodes\":[ b", width: 100), Style())))
        let archive = try DrawingArchive(drawing: drawing)
        let original = [UInt8](archive.entries["drawing.json"]!)
        var inputs = (0...original.count).map { Array(original[0..<$0]) }
        let replacements = Array("\"\\[]{}:,0-.ex \u{1}".utf8) + [0, 0xFF]
        var random = Random(state: 3)
        for index in original.indices {
            var changed = original
            changed[index] = replacements.randomElement(using: &random)!
            inputs.append(changed)
            changed.remove(at: index)
            inputs.append(changed)
        }
        var damaged = archive
        for input in inputs {
            damaged.entries["drawing.json"] = Data(input)
            let fast = outcome { try damaged.readDrawing(fast: true) == drawing }
            let slow = outcome { try damaged.readDrawing(fast: false) == drawing }
            #expect(fast == slow, "\(String(decoding: input, as: UTF8.self))")
        }
    }

    @Test(arguments: [
        #"{"path":{"closed":true,"nodes": []}}"#,
        #"{"path":{"closed":true,"nod\u0065s":[]}}"#,
        #"{"path":{"nodes":[],"closed":false,"extra":"\"nodes\":[1]"}}"#,
        #"{"path":{"closed":true,"nodes":[{"inPoint":{"x":1,"y":2},"anchor":{"x":1,"y":2},"outPoint":{"y":2,"x":1}}]}}"#,
        #"{"path":{"closed":true,"nodes":[]},"other":{"nodes":["]"]}}"#,
        #"{"path":{"closed":true,"nodes":"~nodes-0-0"}}"#,
        #"{"path":{"closed":true,"nodes":[],"nodes":[{"anchor":{"x":1,"y":2},"inPoint":{"x":1,"y":2},"outPoint":{"x":1,"y":2}}]}}"#,
        #"{"path":{"closed":true,"nodes":["#,
    ])
    func otherShapesReadTheSame(_ source: String) {
        expectSameReading(Data(source.utf8))
    }

    @Test func depthIsStillLimited() {
        for depth in 25...35 {
            let open = String(repeating: "[", count: depth)
            let close = String(repeating: "]", count: depth)
            for nodes in ["[]", "[{\"anchor\":{\"x\":1,\"y\":2},\"inPoint\":{\"x\":1,\"y\":2},\"outPoint\":{\"x\":1,\"y\":2}}]"] {
                let data = Data("{\"a\":\(open){\"nodes\":\(nodes)}\(close)}".utf8)
                #expect((NodeArrays.reduce(data) == nil) == ArchiveJSON.isTooDeep(data), "\(depth) \(nodes)")
            }
        }
    }

    // MARK: SVG

    @Test func svgNumbersMatchPrintf() {
        func reference(_ value: Double) -> String {
            guard value.isFinite, abs(value) >= 1e-9 else { return "0" }
            if value == value.rounded(), abs(value) < 1e15 { return String(Int64(value)) }
            return String(format: "%.9g", value)
        }
        var wrong: [Double] = []
        for value in numbers(40_000) {
            for signed in [value, -value] where SVGExporter.number(signed) != reference(signed) { wrong.append(signed) }
        }
        #expect(wrong.isEmpty, "\(wrong.prefix(10).map { "\($0): \(SVGExporter.number($0)) \(reference($0))" })")
    }

    @Test func svgPathDataIsUnchanged() {
        func reference(_ path: PathData) -> String {
            let nodes = path.nodes
            guard let first = nodes.first else { return "" }
            func point(_ p: Vec2) -> String { "\(SVGExporter.number(p.x)) \(SVGExporter.number(p.y))" }
            var result = "M" + point(first.anchor)
            let count = path.closed ? nodes.count + 1 : nodes.count
            var previous = first
            for i in 1..<max(1, count) {
                let node = nodes[i % nodes.count]
                if !previous.hasOutPoint && !node.hasInPoint {
                    result += "L" + point(node.anchor)
                } else {
                    result += "C\(point(previous.outPoint)) \(point(node.inPoint)) \(point(node.anchor))"
                }
                previous = node
            }
            if path.closed { result += "Z" }
            return result
        }
        var paths = awkwardDrawing().layers.flatMap(\.elements).flatMap(\.contours)
        paths += [PathData(points: [Vec2(1, 2)], closed: true), PathData(points: [Vec2(1, 2), Vec2(3, 4)])]
        for path in paths { #expect(SVGExporter.pathData(path) == reference(path)) }
        #expect(SVGExporter.pathData(paths) == paths.map(reference).joined())
    }

    @Test func xmlTextIsEscapedAsBefore() {
        let pieces = ["a", " ", "&", "<", ">", "\"", "'", "\n", "\t", "\r", "\u{0}", "\u{1}", "\u{1F}", "\u{7F}", "é",
                      "\u{FEFF}", "\u{FFFD}", "\u{FFFE}", "\u{FFFF}", "😀", "M0 0L1.5 2Z"]
        var random = Random(state: 5)
        for _ in 0..<3_000 {
            let text = (0..<Int.random(in: 0...4, using: &random)).map { _ in pieces.randomElement(using: &random)! }.joined()
            for attribute in [true, false] {
                var output: [UInt8] = []
                XMLNode.appendEscaped(text, attribute: attribute, to: &output)
                #expect(output == Array(XMLNode.escape(text, attribute: attribute).utf8), "\(text.debugDescription)")
            }
        }
    }
}
