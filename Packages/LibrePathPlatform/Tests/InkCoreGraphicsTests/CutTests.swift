import Foundation
import InkCoreGraphics
import InkEditing
import InkGeometry
import InkModel
import Testing

/// The front path slices the shapes below it.
@MainActor @Suite struct CutTests {
    private func editor() -> Editor {
        Editor(drawing: Drawing(size: Size2(400, 400)), textEngine: CoreTextLayoutEngine(),
               booleanEngine: CGPathBooleanEngine())
    }

    private func draw(_ editor: Editor, _ tool: ToolKind, _ from: Vec2, _ to: Vec2) {
        editor.tool = tool
        editor.pointer(.began, PointerEvent(from))
        editor.pointer(.moved, PointerEvent(from.lerp(to: to, 0.5)))
        editor.pointer(.ended, PointerEvent(to))
        editor.tool = .select
    }

    private func bounds(_ element: Element) -> Rect {
        Rect.union(element.contours.compactMap(\.bounds))!
    }

    @Test func aLineSlicesAShapeInTwo() throws {
        let editor = editor()
        draw(editor, .rectangle, Vec2(50, 50), Vec2(250, 150))
        draw(editor, .line, Vec2(150, 10), Vec2(150, 200))
        editor.perform(.selectAll)
        #expect(editor.canPerform(.cutWithFront))
        editor.perform(.cutWithFront)
        let pieces = editor.drawing.allElements.sorted { bounds($0).minX < bounds($1).minX }
        try #require(pieces.count == 2)
        #expect(abs(bounds(pieces[0]).width - 100) < 0.1)
        #expect(abs(bounds(pieces[1]).width - 100) < 0.1)
        #expect(editor.selection.count == 2)
        editor.undo()
        #expect(editor.drawing.allElements.count == 2)
    }

    @Test func aLineUnderTheShapeCutsItToo() throws {
        let editor = editor()
        draw(editor, .line, Vec2(150, 10), Vec2(150, 200))
        draw(editor, .rectangle, Vec2(50, 50), Vec2(250, 150))
        editor.perform(.selectAll)
        #expect(editor.canPerform(.cutWithFront))
        editor.perform(.cutWithFront)
        let pieces = editor.drawing.allElements
        #expect(pieces.count == 2)
        #expect(pieces.allSatisfy { abs(bounds($0).width - 100) < 0.1 })
    }

    @Test func twoLinesCutAtOnce() {
        let editor = editor()
        draw(editor, .rectangle, Vec2(50, 50), Vec2(350, 150))
        draw(editor, .line, Vec2(150, 10), Vec2(150, 200))
        draw(editor, .line, Vec2(250, 10), Vec2(250, 200))
        editor.perform(.selectAll)
        editor.perform(.cutWithFront)
        #expect(editor.drawing.allElements.count == 3)
    }

    @Test func aFilledShapeLeftOpenCanBeCut() {
        var drawing = Drawing(size: Size2(400, 400))
        let corners = [Vec2(50, 50), Vec2(250, 50), Vec2(250, 150), Vec2(50, 150)]
        let fill = Fill.color(InkColor(red: 1, green: 0, blue: 0))
        drawing.append(Element(content: .path(PathData(points: corners, closed: false), Style(fill: fill))))
        drawing.append(Element(content: .path(PathData(points: [Vec2(150, 10), Vec2(150, 200)], closed: false),
                                              Style(fill: fill))))
        let editor = Editor(drawing: drawing, textEngine: CoreTextLayoutEngine(),
                            booleanEngine: CGPathBooleanEngine())
        editor.perform(.selectAll)
        #expect(editor.canPerform(.cutWithFront))
        editor.perform(.cutWithFront)
        #expect(editor.drawing.allElements.count == 2)
    }

    @Test func linesAloneHaveNothingToCut() {
        let editor = editor()
        draw(editor, .line, Vec2(150, 10), Vec2(150, 200))
        draw(editor, .line, Vec2(50, 100), Vec2(250, 100))
        editor.perform(.selectAll)
        #expect(!editor.canPerform(.cutWithFront))
    }

    @Test func aClosedShapeSplitsInsideFromOutside() throws {
        let editor = editor()
        draw(editor, .rectangle, Vec2(50, 50), Vec2(250, 250))
        draw(editor, .rectangle, Vec2(100, 100), Vec2(200, 200))
        editor.perform(.selectAll)
        editor.perform(.cutWithFront)
        let pieces = editor.drawing.allElements
        try #require(pieces.count == 2)
        // The outer piece keeps its hole.
        #expect(pieces.map(\.contours.count).sorted() == [1, 2])
    }

    @Test func aBladeThatMissesChangesNothing() {
        let editor = editor()
        draw(editor, .rectangle, Vec2(50, 50), Vec2(150, 150))
        draw(editor, .line, Vec2(300, 10), Vec2(300, 200))
        editor.perform(.selectAll)
        let before = editor.drawing
        editor.perform(.cutWithFront)
        #expect(editor.drawing == before)
    }

    @Test(arguments: [BooleanOperation.union, .intersection, .subtract, .exclude])
    func booleanResultsKeepTheShapesFill(_ operation: BooleanOperation) throws {
        let fill = Fill.color(InkColor(red: 1, green: 0, blue: 0))
        var drawing = Drawing(size: Size2(400, 400))
        for x in [50.0, 100.0] {
            let path = PathData.rectangle(Rect(x: x, y: 50, width: 100, height: 100))
            drawing.append(Element(content: .path(path, Style(fill: fill)), opacity: 0.5))
        }
        let editor = Editor(drawing: drawing, textEngine: CoreTextLayoutEngine(),
                            booleanEngine: CGPathBooleanEngine())
        editor.perform(.selectAll)
        editor.perform(.combine(operation))
        let result = try #require(editor.drawing.allElements.first)
        #expect(editor.drawing.allElements.count == 1)
        #expect(result.style?.fill == fill)
        #expect(result.style?.stroke == nil)
        #expect(result.opacity == 0.5)
    }
}
