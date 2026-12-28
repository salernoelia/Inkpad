import InkGeometry
import InkModel
import Testing

@Suite struct ExportScopeTests {
    private let engine = PlaceholderTextLayoutEngine()

    private func square(_ x: Double, _ y: Double) -> Element {
        Element(content: .path(.rectangle(Rect(x: x, y: y, width: 10, height: 10)), Style(fill: .color(.black))))
    }

    /// Two layers: a loose square and a group of two, then one more on top.
    private func drawing() -> (Drawing, loose: ElementID, grouped: ElementID, top: LayerID) {
        var drawing = Drawing(size: Size2(500, 400))
        let loose = drawing.append(square(20, 30))
        drawing.append(Element(content: .group([square(100, 100), square(200, 100)])))
        guard case .group(let children) = drawing.layers[0].elements[1].content else { fatalError("not a group") }
        let grouped = children[0].id
        var upper = drawing.layers[0]
        upper.id = LayerID(999)
        upper.elements = []
        drawing.layers.append(upper)
        drawing.activeLayerID = upper.id
        drawing.append(square(300, 300))
        return (drawing, loose, grouped, upper.id)
    }

    private func count(_ drawing: Drawing) -> Int { drawing.layers.flatMap(\.elements).count }

    @Test func artboardKeepsThePage() {
        let (source, _, _, _) = drawing()
        let result = source.scoped(to: .artboard, trim: false, textEngine: engine)
        #expect(result == source)
    }

    @Test func selectionIsCroppedToWhatWasPicked() {
        let (source, loose, grouped, _) = drawing()
        let result = source.scoped(to: .selection([loose, grouped]), trim: false, textEngine: engine)
        #expect(count(result) == 2)
        #expect(result.layers.count == 1)
        // The squares span (20, 30) to (110, 110).
        #expect(result.size == Size2(90, 80))
    }

    @Test func singleLayerKeepsThePageUnlessTrimmed() {
        let (source, _, _, top) = drawing()
        let whole = source.scoped(to: .layer(top), trim: false, textEngine: engine)
        #expect(count(whole) == 1)
        #expect(whole.size == source.size)
        let trimmed = source.scoped(to: .layer(top), trim: true, textEngine: engine)
        #expect(trimmed.size == Size2(10, 10))
    }

    @Test func aHiddenLayerCanStillBeExportedByItself() {
        var (source, _, _, top) = drawing()
        source.layers[1].visible = false
        let result = source.scoped(to: .layer(top), trim: false, textEngine: engine)
        #expect(result.layers.allSatisfy { $0.visible })
    }
}
