import Foundation
import InkFormats
import InkGeometry
import InkModel
import Testing

@Suite struct WidthFormatTests {
    private let engine = MonoTextEngine()
    private let widths = WidthProfile([.init(0, left: 0, right: 0.5), .init(0.3, left: 2, right: 1), .init(1, left: 0.25, right: 0)])!

    private func drawing(_ style: Style, compound: Bool = false) -> Drawing {
        var drawing = Drawing(size: Size2(400, 400))
        let path = PathData(segments: [BezierSegment(p0: Vec2(50, 50), c1: Vec2(120, 0), c2: Vec2(200, 100), p1: Vec2(300, 60))], closed: false)
        drawing.append(Element(content: compound ? .compoundPath([path, path.transformed(.translation(0, 50))], style) : .path(path, style)))
        return drawing
    }

    private func reopened(_ drawing: Drawing) throws -> (Element, String, [String]) {
        let data = SVGExporter(textEngine: engine).export(drawing)
        let result = try SVGImporter(textEngine: engine).importDrawing(from: data)
        return (try #require(result.drawing.allElements.first), String(decoding: data, as: UTF8.self), result.warnings)
    }

    @Test(arguments: [false, true], [false, true])
    func svgKeepsWidthsAndShowsThemElsewhere(filled: Bool, compound: Bool) throws {
        // Dashes and arrows are remembered under the changing width.
        let stroke = LineStyle(width: 12, cap: .round, color: InkColor(red: 1, green: 0, blue: 0, alpha: 0.5), dash: [4, 2],
                               endArrow: .arrow1, profile: widths)
        let original = drawing(Style(fill: filled ? .color(rgb(0, 200, 0)) : nil, stroke: stroke), compound: compound)
        let (element, text, warnings) = try reopened(original)
        #expect(warnings.isEmpty)
        expectSame(original.allElements[0], element, tolerance: 1e-4)
        #expect(element.style?.stroke?.profile == widths)
        #expect(text.contains("fill-opacity"))
        #expect(!text.contains("stroke-width"))
    }

    @Test func aMaskKeepsItsWidths() throws {
        let inside = Element(content: .path(.rectangle(Rect(x: 60, y: 40, width: 30, height: 30)), Style(fill: .color(rgb(1, 2, 3)))))
        let original = drawing(Style(stroke: LineStyle(width: 6, profile: widths), masked: [inside]))
        let (element, _, warnings) = try reopened(original)
        #expect(warnings.isEmpty)
        #expect(element.style?.stroke?.profile == widths)
        #expect(element.style?.masked?.count == 1)
    }

    @Test func damagedWidthsAreDropped() throws {
        let original = drawing(Style(stroke: LineStyle(width: 6, profile: widths)))
        let text = String(decoding: SVGExporter(textEngine: engine).export(original), as: UTF8.self)
        let damaged = text.replacingOccurrences(of: "stops", with: "stoqs")
        #expect(damaged != text)
        let result = try SVGImporter(textEngine: engine).importDrawing(from: Data(damaged.utf8))
        #expect(!result.warnings.isEmpty)
        #expect(result.drawing.allElements.count == 1)
    }

    @Test func theArchiveKeepsWidths() throws {
        let original = drawing(Style(stroke: LineStyle(width: 6, profile: widths)))
        let restored = try DrawingArchive(drawing: original).readDrawing()
        #expect(restored.allElements.first?.style?.stroke?.profile == widths)
    }
}
