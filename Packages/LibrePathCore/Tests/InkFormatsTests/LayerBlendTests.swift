import Foundation
import InkFormats
import InkGeometry
import InkModel
import Testing

@Suite struct LayerBlendTests {
    private var drawing: Drawing {
        var drawing = Drawing(size: Size2(100, 100))
        drawing.append(Element(content: .path(.rectangle(Rect(x: 0, y: 0, width: 10, height: 10)),
                                              Style(fill: .color(.black)))))
        drawing.layers[0].blendMode = .multiply
        return drawing
    }

    @Test func archiveKeepsTheLayerBlendMode() throws {
        let restored = try DrawingArchive(drawing: drawing).readDrawing()
        #expect(restored.layers[0].blendMode == .multiply)
    }

    @Test func svgKeepsTheLayerBlendModeAndTheLayer() throws {
        let engine = PlaceholderTextLayoutEngine()
        let data = SVGExporter(textEngine: engine).export(drawing)
        #expect(String(decoding: data, as: UTF8.self).contains("mix-blend-mode:multiply"))
        let restored = try SVGImporter(textEngine: engine).importDrawing(from: data).drawing
        #expect(restored.layers.count == 1)
        #expect(restored.layers[0].name == drawing.layers[0].name)
        #expect(restored.layers[0].blendMode == .multiply)
        #expect(restored.layers[0].elements.count == 1)
    }

    @Test func aBlendingLayerIsCompositedAsOne() {
        let list = DisplayListBuilder(geometry: ElementGeometry(drawing: drawing,
                                                                textEngine: PlaceholderTextLayoutEngine()))
            .build(drawing)
        #expect(list.ops.first == .pushGroup(opacity: 1, blend: .multiply, shadow: nil, isolated: true))
        #expect(list.ops.last == .popGroup)
    }
}
