import Foundation
import InkEditing
import InkGeometry
import InkModel
import Testing

@MainActor @Suite struct TextEditingTests {
    private func editorWithText(_ text: String = "Hello") -> (Editor, ElementID) {
        let box = TextBox(text: text, fontName: "Helvetica", fontSize: 24, width: 100,
                          transform: .translation(Vec2(10, 10)))
        let element = Element(content: .text(box, Style(fill: .color(.black))))
        let editor = makeEditor { $0.append(element) }
        let id = editor.elements[0].id
        editor.select([id])
        return (editor, id)
    }

    @Test func typingUndoesAsOneStep() {
        let (editor, id) = editorWithText()
        editor.beginTextEditing(id)
        editor.typeText("Hello w")
        editor.typeText("Hello world")
        editor.endTextEditing()
        #expect(editor.drawing.find(id)?.text == "Hello world")
        #expect(editor.editingText == nil)
        editor.undoManager.undo()
        #expect(editor.drawing.find(id)?.text == "Hello")
    }

    @Test func emptiedBoxIsRemoved() {
        let (editor, id) = editorWithText()
        editor.beginTextEditing(id)
        editor.typeText("")
        editor.endTextEditing()
        #expect(editor.drawing.find(id) == nil)
        #expect(editor.selection.elements.isEmpty)
    }

    @Test func textGoesOnASelectedPath() {
        let (editor, id) = editorWithText("Hello\n\nthere")
        let path = editor.rectangle(100, 100, 120, 80)
        editor.select([id, path])
        editor.requestTextOnPath()
        #expect(editor.elements.count == 1)
        guard case .textOnPath(_, let run, _) = editor.elements[0].content else {
            Issue.record("expected text on a path")
            return
        }
        #expect(run.text == "Hello there")
    }

    @Test func loneTextWaitsForTheNextPathTapped() {
        let (editor, id) = editorWithText()
        editor.rectangle(100, 100, 120, 80)
        editor.select([id])
        editor.tool = .select
        #expect(editor.canPlaceTextOnPath)
        editor.requestTextOnPath()
        #expect(editor.textAwaitingPath == id)
        // A tap on nothing keeps waiting.
        editor.tap(Vec2(350, 350))
        #expect(editor.textAwaitingPath == id)
        editor.tap(Vec2(100, 140))
        #expect(editor.textAwaitingPath == nil)
        #expect(editor.elements.count == 1)
    }

    @Test func askingAgainCallsItOff() {
        let (editor, _) = editorWithText()
        editor.requestTextOnPath()
        editor.requestTextOnPath()
        #expect(editor.textAwaitingPath == nil)
    }
}
