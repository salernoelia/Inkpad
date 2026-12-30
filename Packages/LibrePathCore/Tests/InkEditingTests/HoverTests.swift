import InkEditing
import InkGeometry
import InkModel
import Testing

@MainActor @Suite struct HoverTests {
    private func outlines(_ editor: Editor) -> Int {
        editor.overlay().reduce(0) { count, primitive in
            if case .outlines(let contours, _, _) = primitive { count + contours.count } else { count }
        }
    }

    private func sample(_ editor: Editor) -> InkColor? {
        for case .sample(_, let color) in editor.overlay() { return color }
        return nil
    }

    @Test func hoveringOutlinesWhatAClickWouldPick() {
        let editor = makeEditor()
        _ = editor.rectangle(10, 10, 40, 40)
        editor.select([])
        editor.tool = .select
        editor.hover(at: Vec2(30, 30))
        #expect(outlines(editor) == 1)
        editor.hover(at: Vec2(300, 300))
        #expect(outlines(editor) == 0)
        editor.hover(at: Vec2(30, 30))
        editor.hover(at: nil)
        #expect(outlines(editor) == 0)
    }

    @Test func drawingToolsDoNotHighlight() {
        let editor = makeEditor()
        _ = editor.rectangle(10, 10, 40, 40)
        editor.select([])
        editor.tool = .rectangle
        editor.hover(at: Vec2(30, 30))
        #expect(outlines(editor) == 0)
    }

    @Test func eyedropperShowsTheColourUntilTheTouchEnds() {
        let editor = makeEditor()
        _ = editor.rectangle(10, 10, 40, 40)
        editor.select([])
        editor.tool = .eyedropper
        editor.pointer(.began, PointerEvent(Vec2(30, 30), device: .touch))
        #expect(sample(editor) != nil)
        editor.pointer(.ended, PointerEvent(Vec2(30, 30), device: .touch))
        #expect(sample(editor) == nil)
    }

    @Test func predictedPointsAreDrawnButNotKept() throws {
        let editor = makeEditor()
        editor.tool = .freehand
        editor.pointer(.began, PointerEvent(Vec2(10, 10), device: .pencil))
        editor.pointer(.moved, PointerEvent(Vec2(60, 10), device: .pencil))
        editor.predict([Vec2(200, 10)])
        let shown = try #require(editor.preview.additions.first?.contours.first?.bounds)
        #expect(shown.maxX > 199)
        editor.pointer(.ended, PointerEvent(Vec2(60, 10), device: .pencil))
        let kept = try #require(editor.elements.first?.contours.first?.bounds)
        #expect(kept.maxX < 61)
    }
}
