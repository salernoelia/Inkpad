import Foundation
@testable import InkFormats
import InkGeometry
import InkModel
import Testing

@Suite struct BrushFormatTests {
    private let engine = MonoTextEngine()
    private let id = PatternID("tile")

    private func drawing(_ style: (PatternID) -> Style) -> Drawing {
        var drawing = Drawing(size: Size2(400, 400))
        drawing.patterns[id] = PatternTile(name: "Leaf", elements: [
            Element(id: ElementID(90), content: .path(.oval(in: Rect(x: 2, y: 2, width: 16, height: 6)), Style(fill: .color(rgb(0, 128, 0))))),
        ], size: Size2(20, 10))
        drawing.append(Element(content: .path(.line(from: Vec2(50, 50), to: Vec2(250, 90)), style(id))))
        return drawing
    }

    private let brush = PathBrush(pattern: PatternID("tile"), spacing: 0.5, offset: 0.25, bends: false, turns: false, stopsAtCorners: false, flips: true)

    @Test func svgKeepsTheBrushAndShowsItsTilesElsewhere() throws {
        for filled in [false, true] {
            let original = drawing { Style(fill: filled ? .pattern(PatternFill(pattern: $0)) : nil, stroke: LineStyle(width: 12, brush: brush)) }
            let data = SVGExporter(textEngine: engine).export(original)
            let result = try SVGImporter(textEngine: engine).importDrawing(from: data)
            #expect(result.warnings.isEmpty)
            #expect(result.drawing.allElements.count == 1)
            let stroke = try #require(result.drawing.allElements.first?.style?.stroke)
            #expect(stroke.brush == brush)
            #expect(result.drawing.patterns[id]?.name == "Leaf")
            #expect(result.drawing.patterns.count == 1)
            #expect((result.drawing.allElements[0].style?.fill != nil) == filled)
            // The tile's own artwork and one shape for each of the tiles.
            #expect(String(decoding: data, as: UTF8.self).components(separatedBy: "<path").count > 7)
        }
    }

    @Test func aBrushWithoutItsTileBecomesALine() throws {
        let original = drawing { _ in Style(stroke: LineStyle(width: 12, brush: brush)) }
        let text = String(decoding: SVGExporter(textEngine: engine).export(original), as: UTF8.self)
        let damaged = text.replacingOccurrences(of: "inkpad:tile=", with: "inkpad:tilo=")
        let element = try #require(SVGImporter(textEngine: engine).importDrawing(from: Data(damaged.utf8)).drawing.allElements.first)
        #expect(element.style?.stroke?.width == 12)
        #expect(element.style?.stroke?.brush == nil)
    }

    @Test func tilesThatBrushThemselvesAreDropped() {
        let own = PatternTile(name: "Own", elements: [
            Element(content: .path(.line(from: .zero, to: Vec2(9, 0)), Style(stroke: LineStyle(brush: PathBrush(pattern: id))))),
        ], size: Size2(10, 10))
        #expect(ModelSanitizer.acyclic([id: own]).isEmpty)
    }

    @Test func aStyleFromBeforeBrushesStillReads() throws {
        let data = try JSONEncoder().encode(LineStyle(width: 3))
        #expect(!String(decoding: data, as: UTF8.self).contains("brush"))
        #expect(try JSONDecoder().decode(LineStyle.self, from: data) == LineStyle(width: 3))
    }
}
