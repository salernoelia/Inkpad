import InkEditing
import InkGeometry
import InkModel
import Testing

@MainActor @Suite struct PointCommandTests {
    /// A selected square with its first corner picked.
    private func pickedCorner() -> Editor {
        let editor = makeEditor()
        editor.rectangle(100, 100, 100, 100)
        editor.tool = .directSelect
        editor.tap(Vec2(100, 100))
        return editor
    }

    private func node(_ editor: Editor) -> BezierNode {
        let ref = editor.selection.nodes.first!
        return editor.elements[0].path!.nodes[ref.node]
    }

    @Test func aCornerBecomesACurveAndBack() {
        let editor = pickedCorner()
        #expect(editor.selection.nodes.count == 1)
        #expect(!editor.canPerform(.cornerAnchors))
        editor.perform(.smoothAnchors)
        #expect(!node(editor).isCorner)
        #expect(!editor.canPerform(.smoothAnchors))
        editor.perform(.cornerAnchors)
        #expect(!node(editor).hasInPoint && !node(editor).hasOutPoint)
    }

    @Test func addingAPointSelectsIt() {
        let editor = pickedCorner()
        editor.perform(.insertAnchor)
        #expect(editor.elements[0].path?.nodes.count == 5)
        #expect(editor.selection.nodes.first?.node == 1)
    }

    @Test func splittingOpensAClosedPath() {
        let editor = pickedCorner()
        editor.perform(.splitAtAnchor)
        #expect(editor.elements[0].path?.closed == false)
        #expect(editor.selection.nodes.isEmpty)
    }

    @Test func tappingTheObjectLetsGoOfItsPoint() {
        let editor = pickedCorner()
        editor.tap(Vec2(150, 150))
        #expect(editor.selection.nodes.isEmpty)
        #expect(editor.selection.count == 1)
    }

    @Test func nothingToDoWithoutAPoint() {
        let editor = makeEditor()
        editor.rectangle(100, 100, 100, 100)
        for command in [Command.smoothAnchors, .cornerAnchors, .insertAnchor, .splitAtAnchor] {
            #expect(!editor.canPerform(command))
        }
    }
}
