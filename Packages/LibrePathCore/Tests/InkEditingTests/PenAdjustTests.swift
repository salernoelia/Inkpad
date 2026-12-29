import InkEditing
import InkGeometry
import InkModel
import Testing

/// Handles and anchors can be dragged while the pen stays the active tool.
@MainActor @Suite struct PenAdjustTests {
    private func nodes(_ editor: Editor) -> [BezierNode] { editor.elements.first?.contours.first?.nodes ?? [] }

    /// Three anchors, the last one pulled out into a smooth curve.
    private func drawing() -> Editor {
        let editor = makeEditor()
        editor.tool = .pen
        editor.drag(Vec2(100, 100), Vec2(100, 100))
        editor.drag(Vec2(200, 100), Vec2(200, 100))
        editor.drag(Vec2(300, 100), Vec2(300, 160))
        return editor
    }

    @Test func aHandleOfTheNewestAnchorCanBeDraggedAgain() {
        let editor = drawing()
        #expect(nodes(editor)[2].outPoint.distance(to: Vec2(300, 160)) < 1e-9)
        editor.drag(Vec2(300, 160), Vec2(360, 160))
        #expect(nodes(editor).count == 3)
        #expect(nodes(editor)[2].outPoint.distance(to: Vec2(360, 160)) < 1e-9)
        // The opposite handle turns with it, keeping its length, so that the
        // curve stays smooth.
        let node = nodes(editor)[2]
        #expect(abs(node.inPoint.distance(to: node.anchor) - 60) < 1e-9)
        #expect(abs(node.inPoint.distance(to: node.outPoint)
            - node.inPoint.distance(to: node.anchor) - node.outPoint.distance(to: node.anchor)) < 1e-9)
        #expect(editor.isDrawingWithPen)
    }

    @Test func thePathContinuesAfterAnAdjustment() {
        let editor = drawing()
        editor.drag(Vec2(300, 160), Vec2(340, 150))
        editor.drag(Vec2(400, 100), Vec2(400, 100))
        #expect(editor.elements.count == 1)
        #expect(nodes(editor).count == 4)
    }

    @Test func anEarlierAnchorIsMovedRatherThanDrawnOver() {
        let editor = drawing()
        editor.drag(Vec2(200, 100), Vec2(200, 40))
        #expect(nodes(editor).count == 3)
        #expect(nodes(editor)[1].anchor.distance(to: Vec2(200, 40)) < 1e-9)
        editor.undo()
        #expect(nodes(editor)[1].anchor.distance(to: Vec2(200, 100)) < 1e-9)
    }

    @Test func undoingAPointKeepsThePathGoing() {
        let editor = drawing()
        editor.undo()
        #expect(editor.isDrawingWithPen)
        editor.drag(Vec2(400, 100), Vec2(400, 100))
        #expect(editor.elements.count == 1)
        #expect(nodes(editor).count == 3)
    }

    @Test func undoingTheFirstPointEndsThePath() {
        let editor = makeEditor()
        editor.tool = .pen
        editor.drag(Vec2(100, 100), Vec2(100, 100))
        editor.undo()
        #expect(!editor.isDrawingWithPen)
    }

    /// The only way to leave a path open by touch without changing tools.
    @Test func aDoubleTapEndsAnOpenPath() {
        let editor = drawing()
        editor.tap(Vec2(400, 100))
        editor.pointer(.began, PointerEvent(Vec2(400, 100), tapCount: 2))
        editor.pointer(.ended, PointerEvent(Vec2(400, 100), tapCount: 2))
        #expect(!editor.isDrawingWithPen)
        #expect(nodes(editor).count == 4)
        #expect(editor.elements[0].path?.closed == false)
    }

    @Test func handlesOfAClosedPathStayEditable() {
        let editor = drawing()
        editor.drag(Vec2(100, 100), Vec2(100, 100))
        #expect(!editor.isDrawingWithPen)
        // Touch the middle anchor to bring up its handles.
        editor.drag(Vec2(200, 100), Vec2(200, 100))
        editor.drag(Vec2(200, 100), Vec2(200, 50))
        #expect(editor.elements.count == 1)
        #expect(nodes(editor)[1].anchor.distance(to: Vec2(200, 50)) < 1e-9)
    }
}
