import Foundation
import InkFormats
import InkGeometry
import InkModel
import Testing

@Suite struct EffectFormatTests {
    private let kinds: [Effect.Kind] = [
        .warp(Warp(.fish, bend: -0.4, horizontal: 0.1, vertical: 0.2, axis: .vertical)),
        .envelope(Envelope(columns: 2, rows: 3)), .twirl(angle: 1.5),
        .roughen(size: 3, detail: 12, smooth: true, seed: 77), .zigzag(amplitude: 4, ridges: 5, smooth: false),
        .puckerBloat(amount: -0.5), .roundCorners(radius: 6), .offset(distance: -2, join: .bevel),
    ]

    private func drawing(_ stack: EffectStack) -> Drawing {
        var drawing = Drawing(size: Size2(200, 200))
        drawing.append(Element(content: .path(.rectangle(Rect(x: 20, y: 20, width: 100, height: 60)),
                                              Style(fill: .color(.black))), effects: stack))
        return drawing
    }

    @Test func archiveKeepsEffects() throws {
        let stack = EffectStack(kinds.map { Effect($0) } , frame: .rotation(0.3), distortStroke: true)
        let restored = try DrawingArchive(drawing: drawing(stack)).readDrawing()
        #expect(restored.layers[0].elements[0].effects == stack)
        let tweak = EffectStack([Effect(.tweak(amount: Vec2(1, 2), seed: 3), enabled: false)])
        #expect(try DrawingArchive(drawing: drawing(tweak)).readDrawing().layers[0].elements[0].effects == tweak)
    }

    @Test func clipboardKeepsEffects() throws {
        let source = drawing(EffectStack([Effect(kinds[0])]))
        let data = try ElementFragment(elements: source.layers[0].elements, from: source).encoded()
        #expect(try ElementFragment(data: data).elements[0].effects == source.layers[0].elements[0].effects)
    }

    @Test func unusableSettingsAreDropped() throws {
        func restored(_ stack: EffectStack) throws -> EffectStack? {
            try DrawingArchive(drawing: drawing(stack)).readDrawing().layers[0].elements[0].effects
        }
        #expect(try restored(EffectStack([Effect(.envelope(Envelope(columns: 40, rows: 1, points: [])))])) == nil)
        #expect(try restored(EffectStack([Effect(kinds[0])], frame: .scale(0, 0))) == nil)
        #expect(try restored(EffectStack(Array(repeating: Effect(kinds[2]), count: 30)))?.effects.count == 8)
        let wild = try restored(EffectStack([Effect(.warp(Warp(.arc, bend: 900)))]))
        #expect(wild?.effects.first?.kind == .warp(Warp(.arc, bend: 1)))
    }

    @Test func svgHoldsTheResult() throws {
        let engine = PlaceholderTextLayoutEngine()
        let source = drawing(EffectStack([Effect(.warp(Warp(.arch, bend: 1)))]))
        let data = SVGExporter(textEngine: engine).export(source)
        let element = try SVGImporter(textEngine: engine).importDrawing(from: data).drawing.layers[0].elements[0]
        #expect(element.effects == nil)
        #expect((element.contours.first?.bounds?.minY ?? 20) < 0)
    }
}
