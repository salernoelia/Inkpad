import InkEditing
import InkGeometry
import InkModel
import Testing

/// The outlined pointer picks points, the filled ones whole objects.
@MainActor @Suite struct DirectSelectTests {
    private func twoSquares() -> Editor {
        let editor = makeEditor()
        editor.rectangle(100, 100, 50, 50)
        editor.rectangle(200, 100, 50, 50)
        editor.select([])
        editor.tool = .directSelect
        return editor
    }

    private func picked(_ editor: Editor) -> [Vec2] {
        editor.selection.nodes.compactMap { ref in
            editor.drawing.find(ref.element)?.contours[ref.contour].nodes[ref.node].anchor
        }.sorted { ($0.x, $0.y) < ($1.x, $1.y) }
    }

    @Test func aBoxPicksPointsAcrossSeveralPaths() {
        let editor = twoSquares()
        editor.drag(Vec2(130, 90), Vec2(220, 110))
        #expect(picked(editor) == [Vec2(150, 100), Vec2(200, 100)])
        #expect(editor.selection.elements.count == 2)
        #expect(editor.actionBar == .pointBar)
    }

    @Test func aBoxAroundAWholeShapeStillPicksItsPoints() {
        let editor = twoSquares()
        editor.drag(Vec2(90, 90), Vec2(160, 160))
        #expect(editor.selection.nodes.count == 4)
        #expect(editor.selection.elements.count == 1)
    }

    @Test func tapsGatherPointsAndTapAgainLetsOneGo() {
        let editor = twoSquares()
        editor.tap(Vec2(100, 100))
        editor.tap(Vec2(250, 150))
        #expect(picked(editor) == [Vec2(100, 100), Vec2(250, 150)])
        editor.tap(Vec2(100, 100))
        #expect(picked(editor) == [Vec2(250, 150)])
    }

    @Test func aTapOnAShapeShowsItsPointsWithoutPickingAny() {
        let editor = twoSquares()
        editor.tap(Vec2(125, 125))
        #expect(editor.selection.elements.count == 1)
        #expect(editor.selection.nodes.isEmpty)
        #expect(editor.actionBar == .pathBar)
    }

    @Test func aTapOnNothingLetsEverythingGo() {
        let editor = twoSquares()
        editor.tap(Vec2(100, 100))
        editor.tap(Vec2(350, 350))
        #expect(editor.selection.isEmpty && editor.selection.nodes.isEmpty)
        #expect(editor.actionBar == nil)
    }

    @Test func draggingOnePickedPointMovesThemAll() {
        let editor = twoSquares()
        editor.drag(Vec2(90, 90), Vec2(260, 110))
        editor.drag(Vec2(100, 100), Vec2(100, 80))
        #expect(picked(editor) == [Vec2(100, 80), Vec2(150, 80), Vec2(200, 80), Vec2(250, 80)])
        editor.undo()
        #expect(editor.elements.allSatisfy { $0.path?.bounds?.minY == 100 })
    }

    @Test func draggingAnUnpickedPointMovesItAlone() {
        let editor = twoSquares()
        editor.tap(Vec2(100, 100))
        editor.drag(Vec2(250, 150), Vec2(280, 180))
        #expect(picked(editor) == [Vec2(280, 180)])
        #expect(editor.elements[0].path?.bounds?.minX == 100)
    }

    @Test(arguments: [ToolKind.select, .lassoSelect, .lineSelect])
    func theFilledPointersNeverPickPoints(tool: ToolKind) {
        let editor = twoSquares()
        editor.tool = tool
        editor.drag(Vec2(90, 90), Vec2(130, 110))
        #expect(editor.selection.nodes.isEmpty)
        #expect(editor.selection.elements.count == 1)
    }

    @Test func goingBackToTheObjectPointerLetsGoOfPoints() {
        let editor = twoSquares()
        editor.tap(Vec2(100, 100))
        editor.tool = .select
        #expect(editor.selection.nodes.isEmpty)
        #expect(editor.selection.elements.count == 1)
    }
}
