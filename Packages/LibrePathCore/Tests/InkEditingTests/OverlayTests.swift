import InkEditing
import InkGeometry
import InkModel
import Testing

/// Which anchors the canvas chrome shows.
@MainActor @Suite struct OverlayTests {
    private func anchors(_ editor: Editor) -> [Vec2] {
        editor.overlay().compactMap { if case .anchor(let p, _, _) = $0 { p } else { nil } }
    }

    private func touch(_ editor: Editor, _ phase: PointerPhase, _ point: Vec2) {
        editor.pointer(phase, PointerEvent(point, device: .touch))
    }

    /// An editor with the outlined pointer, which is the one that shows points.
    private func pointEditor() -> Editor {
        let editor = makeEditor()
        editor.tool = .directSelect
        return editor
    }

    @Test(arguments: [ToolKind.select, .lassoSelect, .lineSelect])
    func theObjectPointersShowNoAnchors(tool: ToolKind) {
        let editor = makeEditor()
        editor.rectangle(10, 10, 50, 50)
        editor.tool = tool
        editor.perform(.selectAll)
        #expect(anchors(editor).isEmpty)
        editor.tool = .directSelect
        #expect(anchors(editor).count == 4)
    }

    @Test func aGroupShowsTheAnchorsOfEverythingInIt() {
        let editor = pointEditor()
        editor.rectangle(10, 10, 50, 50)
        editor.rectangle(100, 10, 50, 50)
        editor.perform(.selectAll)
        editor.perform(.group)
        editor.rectangle(200, 10, 50, 50)
        editor.perform(.selectAll)
        editor.perform(.group)
        let grouped = editor.drawing.allElements.contains { $0.isGroup }
        #expect(grouped)
        #expect(anchors(editor).count == 12)
        #expect(anchors(editor).contains(Vec2(150, 60)))
    }

    @Test func manyObjectsStillShowTheirAnchors() {
        let editor = pointEditor()
        for i in 0..<30 { editor.rectangle(Double(i) * 12, 10, 10, 10) }
        editor.perform(.selectAll)
        #expect(anchors(editor).count == 120)
    }

    @Test func aHugeSelectionShowsOutlinesOnly() {
        let editor = pointEditor()
        for i in 0..<(Editor.anchorLimit / 4 + 1) {
            editor.rectangle(Double(i % 100) * 4, Double(i / 100) * 4, 3, 3)
        }
        editor.perform(.selectAll)
        #expect(anchors(editor).isEmpty)
    }

    /// The first finger of a pinch lands on the canvas before the second one.
    @Test func aRestingFingerDoesNotChangeTheChrome() {
        let editor = makeEditor()
        let left = editor.rectangle(10, 10, 50, 50)
        editor.rectangle(100, 10, 50, 50)
        editor.select([left])
        let before = editor.overlay()

        touch(editor, .began, Vec2(125, 35))
        #expect(editor.overlay() == before)
        touch(editor, .cancelled, Vec2(125, 35))
        #expect(editor.overlay() == before)

        // Empty canvas: the selection must not blink away either.
        touch(editor, .began, Vec2(300, 300))
        #expect(editor.overlay() == before)
        touch(editor, .cancelled, Vec2(300, 300))
        #expect(editor.selection.elements == [left])
    }

    @Test func aTapShowsTheNewSelectionOnLift() {
        let editor = pointEditor()
        let left = editor.rectangle(10, 10, 50, 50)
        editor.rectangle(100, 10, 50, 50)
        editor.select([left])

        touch(editor, .began, Vec2(125, 35))
        touch(editor, .ended, Vec2(125, 35))
        #expect(anchors(editor).allSatisfy { $0.x >= 100 })
        #expect(anchors(editor).count == 4)
    }

    @Test func aDragShowsTheNewSelectionOnceItMoves() {
        let editor = makeEditor()
        let id = editor.rectangle(100, 10, 50, 50)
        editor.select([])

        touch(editor, .began, Vec2(125, 35))
        #expect(editor.displayedSelection.isEmpty)
        touch(editor, .moved, Vec2(125, 135))
        #expect(editor.displayedSelection.elements == [id])
    }
}
