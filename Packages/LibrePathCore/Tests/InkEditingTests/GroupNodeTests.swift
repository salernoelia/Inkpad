import InkEditing
import InkGeometry
import InkModel
import Testing

/// Anchors inside a selected group can be edited directly.
@MainActor @Suite struct GroupNodeTests {
    /// Two rectangles in a group, the group selected.
    private func grouped() -> Editor {
        let editor = makeEditor()
        editor.rectangle(10, 10, 100, 100)
        editor.rectangle(200, 10, 100, 100)
        editor.perform(.selectAll)
        editor.perform(.group)
        editor.tool = .directSelect
        return editor
    }

    private func anchors(_ editor: Editor) -> [Vec2] {
        (editor.elements.first?.children ?? []).flatMap { $0.contours.flatMap(\.nodes).map(\.anchor) }
    }

    @Test func draggingAnAnchorReshapesOnlyThatMember() {
        let editor = grouped()
        let group = editor.selection.elements
        editor.drag(Vec2(10, 10), Vec2(40, 60))
        #expect(anchors(editor).contains(Vec2(40, 60)))
        #expect(!anchors(editor).contains(Vec2(10, 10)))
        #expect(anchors(editor).contains(Vec2(300, 110)))
        #expect(editor.selection.elements == group)
        // The anchor stays selected, so that it can be dragged again.
        #expect(editor.selection.nodes.count == 1)
        editor.drag(Vec2(40, 60), Vec2(50, 70))
        #expect(anchors(editor).contains(Vec2(50, 70)))
        editor.undo()
        editor.undo()
        #expect(anchors(editor).contains(Vec2(10, 10)))
    }

    @Test func draggingElsewhereStillMovesTheWholeGroup() {
        let editor = grouped()
        editor.tool = .select
        editor.drag(Vec2(60, 60), Vec2(90, 100))
        #expect(anchors(editor).contains(Vec2(40, 50)))
        #expect(anchors(editor).contains(Vec2(230, 50)))
    }

    @Test func movingTheGroupAfterEditingAnAnchorMovesAllOfIt() {
        let editor = grouped()
        editor.drag(Vec2(10, 10), Vec2(20, 20))
        editor.tool = .select
        editor.drag(Vec2(250, 60), Vec2(260, 70))
        #expect(anchors(editor).contains(Vec2(30, 30)))
        #expect(anchors(editor).contains(Vec2(210, 20)))
    }

    @Test func nudgingMovesTheSelectedAnchor() {
        let editor = grouped()
        editor.tap(Vec2(10, 10))
        editor.perform(.nudge(Vec2(-1, 0)))
        #expect(anchors(editor).contains(Vec2(9, 10)))
        #expect(anchors(editor).contains(Vec2(200, 10)))
    }

    @Test func handlesOfAnAnchorInAGroupCanBePulledOut() {
        let editor = makeEditor()
        editor.tool = .oval
        editor.drag(Vec2(10, 10), Vec2(110, 110))
        editor.drag(Vec2(200, 10), Vec2(300, 110))
        editor.tool = .directSelect
        editor.perform(.selectAll)
        editor.perform(.group)
        let node = editor.elements[0].children![0].contours[0].nodes[0]
        editor.tap(node.anchor)
        let target = node.outPoint + Vec2(15, 5)
        editor.drag(node.outPoint, target)
        let moved = editor.elements[0].children![0].contours[0].nodes[0]
        #expect(moved.anchor == node.anchor)
        #expect(moved.outPoint.distance(to: target) < 1e-9)
    }

    @Test func anAnchorInAGroupCanBeDeleted() {
        let editor = grouped()
        editor.tap(Vec2(10, 10))
        editor.perform(.deleteAnchors)
        #expect(anchors(editor).count == 7)
    }
}
