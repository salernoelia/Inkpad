import InkEditing
import InkGeometry
import InkModel
import Testing

@MainActor @Suite struct MultiSelectTests {
    private func threeSquares() -> Editor {
        let editor = makeEditor()
        for x in [10.0, 200, 390] { editor.rectangle(x, 10, 100, 100) }
        editor.perform(.selectNone)
        return editor
    }

    @Test func tapsAddAndTakeAway() {
        let editor = threeSquares()
        editor.tap(Vec2(60, 60))
        editor.addsToSelection = true
        editor.tap(Vec2(250, 60))
        editor.tap(Vec2(440, 60))
        #expect(editor.selection.count == 3)
        editor.tap(Vec2(250, 60))
        #expect(editor.selection.count == 2)
        // Missing everything keeps what was gathered.
        editor.tap(Vec2(700, 500))
        #expect(editor.selection.count == 2)
    }

    @Test func offATapReplacesTheSelection() {
        let editor = threeSquares()
        editor.tap(Vec2(60, 60))
        editor.tap(Vec2(250, 60))
        #expect(editor.selection.count == 1)
    }
}
