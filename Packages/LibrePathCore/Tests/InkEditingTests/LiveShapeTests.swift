import InkEditing
import InkGeometry
import InkModel
import Testing

@MainActor @Suite struct LiveShapeTests {
    private func drawn() -> (Editor, ElementID) {
        let editor = makeEditor()
        editor.tool = .rectangle
        editor.drag(Vec2(10, 10), Vec2(210, 110))
        return (editor, editor.elements[0].id)
    }

    @Test func cornerRadiusReachesTheRectangleJustDrawn() {
        let (editor, _) = drawn()
        #expect(editor.elements[0].path?.nodes.count == 4)
        editor.options.cornerRadius = 20
        #expect(editor.elements[0].path?.nodes.count == 8)
        editor.options.cornerRadius = 0
        #expect(editor.elements[0].path?.nodes.count == 4)
    }

    @Test func aDeselectedShapeIsLeftAlone() {
        let (editor, _) = drawn()
        editor.perform(.selectNone)
        editor.options.cornerRadius = 20
        #expect(editor.elements[0].path?.nodes.count == 4)
    }

    @Test func anEditedShapeIsLeftAlone() {
        let (editor, _) = drawn()
        editor.perform(.nudge(Vec2(5, 0)))
        let moved = editor.elements[0].path
        editor.options.cornerRadius = 20
        #expect(editor.elements[0].path == moved)
    }

    @Test func oneSliderDragIsOneUndoStep() {
        let (editor, _) = drawn()
        editor.beginInteraction("Adjust Shape")
        editor.options.cornerRadius = 10
        editor.options.cornerRadius = 30
        editor.endInteraction()
        editor.undo()
        #expect(editor.elements[0].path?.nodes.count == 4)
        editor.undo()
        #expect(editor.elements.isEmpty)
    }

    @Test func nothingIsDrawnIntoALockedLayer() {
        let editor = makeEditor { $0.layers[0].locked = true }
        var asked = 0
        editor.onRequest = { if $0 == .explainBlockedLayer { asked += 1 } }
        for tool in [ToolKind.rectangle, .freehand, .pen, .text] {
            editor.tool = tool
            editor.drag(Vec2(10, 10), Vec2(210, 110))
        }
        #expect(editor.elements.isEmpty)
        #expect(asked == 4)
    }
}
