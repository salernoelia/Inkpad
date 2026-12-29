import Foundation
import InkFormats
import InkGeometry
import InkModel
import Testing

@Suite struct ReplicaPatternFormatTests {
    private static let scatter = PatternScatter(turn: 0.3, resize: 0.2, shift: 0.4, noiseSize: 6, seed: 9)

    private var drawing: Drawing {
        var drawing = Drawing(size: Size2(200, 200))
        let square = Element(content: .path(.rectangle(Rect(x: 0, y: 0, width: 10, height: 10)),
                                            Style(fill: .color(.black))))
        let id = PatternID("mine")
        drawing.patterns[id] = PatternTile(name: "Squares", elements: [square], size: Size2(20, 20))
        let fill = PatternFill(pattern: id, gap: Vec2(4, 6), layout: .brick, scatter: Self.scatter)
        drawing.append(Element(content: .path(.rectangle(Rect(x: 0, y: 0, width: 100, height: 80)),
                                              Style(fill: .pattern(fill)))))
        let mirror = Replicator(.symmetry(origin: Vec2(100, 100), angle: .pi / 2, order: 1, reflect: true))
        drawing.append(Element(content: .replica(mirror, [square])))
        return drawing
    }

    private func check(_ restored: Drawing) {
        let elements = restored.layers[0].elements
        #expect(elements.count == 2)
        let fill = elements.first?.style?.fill?.pattern
        #expect(fill?.gap == Vec2(4, 6))
        #expect(fill?.layout == .brick)
        #expect(fill?.scatter == Self.scatter)
        #expect(fill.flatMap { restored.patterns[$0.pattern] }?.size == Size2(20, 20))
        #expect(elements.last?.replicator?.transforms.count == 2)
        #expect(elements.last?.children?.count == 1)
    }

    @Test func archiveKeepsMirrorsAndPatterns() throws {
        check(try DrawingArchive(drawing: drawing).readDrawing())
    }

    @Test func svgKeepsMirrorsAndPatterns() throws {
        let engine = PlaceholderTextLayoutEngine()
        let data = SVGExporter(textEngine: engine).export(drawing)
        let text = String(decoding: data, as: UTF8.self)
        #expect(text.contains("<pattern"))
        #expect(text.contains("<use"))
        check(try SVGImporter(textEngine: engine).importDrawing(from: data).drawing)
    }

    @Test func fragmentsCarryTheTile() throws {
        let source = drawing
        let fragment = ElementFragment(elements: source.layers[0].elements, from: source)
        let restored = try ElementFragment(data: try fragment.encoded())
        #expect(restored.patterns.count == 1)
    }
}
