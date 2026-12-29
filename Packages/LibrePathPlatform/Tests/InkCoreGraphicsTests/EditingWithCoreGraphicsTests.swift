import Foundation
import InkCoreGraphics
import InkEditing
import InkGeometry
import InkModel
import Testing

@MainActor @Suite struct EditingWithCoreGraphicsTests {
    private func editor() -> Editor {
        Editor(drawing: Drawing(size: Size2(400, 400)), textEngine: CoreTextLayoutEngine(),
               booleanEngine: CGPathBooleanEngine())
    }

    private func drag(_ editor: Editor, _ from: Vec2, _ to: Vec2) {
        editor.pointer(.began, PointerEvent(from))
        editor.pointer(.moved, PointerEvent(from.lerp(to: to, 0.5)))
        editor.pointer(.ended, PointerEvent(to))
    }

    @discardableResult
    private func rectangle(_ editor: Editor, _ rect: Rect) -> ElementID {
        editor.tool = .rectangle
        drag(editor, rect.origin, Vec2(rect.maxX, rect.maxY))
        editor.tool = .select
        return editor.drawing.allElements.last!.id
    }

    private func filled(_ element: Element, _ point: Vec2) -> Bool {
        PathData.contains(point, paths: element.contours, fillRule: element.style?.fillRule ?? .nonZero)
    }

    @Test func uniteAndSubtract() throws {
        let editor = editor()
        let a = rectangle(editor, Rect(x: 0, y: 0, width: 100, height: 100))
        editor.apply(.fill(.color(.red)))
        let b = rectangle(editor, Rect(x: 50, y: 50, width: 100, height: 100))
        editor.select([a, b])
        editor.perform(.combine(.subtract))
        var result = try #require(editor.drawing.allElements.first)
        #expect(editor.drawing.allElements.count == 1)
        #expect(result.style?.fill == .color(.red), "keeps the bottom object's style")
        #expect(filled(result, Vec2(25, 25)) && !filled(result, Vec2(75, 75)) && !filled(result, Vec2(125, 125)))

        editor.undo()
        editor.select([a, b])
        editor.perform(.combine(.union))
        result = try #require(editor.drawing.allElements.first)
        #expect(filled(result, Vec2(25, 25)) && filled(result, Vec2(75, 75)) && filled(result, Vec2(125, 125)))
        #expect(!filled(result, Vec2(125, 25)))
    }

    @Test func eraserCutsThroughAShape() throws {
        let editor = editor()
        rectangle(editor, Rect(x: 100, y: 100, width: 200, height: 100))
        editor.select([])
        editor.tool = .eraser
        drag(editor, Vec2(200, 50), Vec2(200, 250))
        let result = try #require(editor.drawing.allElements.first)
        #expect(result.contours.count == 2)
        #expect(filled(result, Vec2(150, 150)) && filled(result, Vec2(250, 150)))
        #expect(!filled(result, Vec2(200, 150)))
        editor.undo()
        #expect(editor.drawing.allElements.first?.contours.count == 1)
    }

    @Test func eraserSplitsAnOpenPath() throws {
        let editor = editor()
        editor.tool = .line
        drag(editor, Vec2(50, 200), Vec2(350, 200))
        editor.select([])
        editor.tool = .eraser
        drag(editor, Vec2(200, 150), Vec2(200, 250))
        let result = try #require(editor.drawing.allElements.first)
        #expect(result.contours.count == 2)
        #expect(abs(result.contours[0].nodes.last!.anchor.x - 190) < 1)
        #expect(abs(result.contours[1].nodes.first!.anchor.x - 210) < 1, "\(result.contours)")
    }

    @Test func erasingEverythingRemovesTheElement() {
        let editor = editor()
        rectangle(editor, Rect(x: 100, y: 100, width: 10, height: 10))
        editor.select([])
        editor.tool = .eraser
        editor.options.eraserSize = 100
        drag(editor, Vec2(90, 105), Vec2(120, 105))
        #expect(editor.drawing.allElements.isEmpty)
    }

    @Test func outlineStrokeKeepsTheFillUnderneath() {
        let editor = editor()
        rectangle(editor, Rect(x: 100, y: 100, width: 100, height: 100))
        editor.apply(.strokeWidth(20))
        editor.apply(.strokeColor(.blue))
        editor.perform(.outlineStroke)
        let elements = editor.drawing.allElements
        #expect(elements.count == 2)
        #expect(elements[0].style?.stroke == nil)
        #expect(elements[1].style?.fill == .color(.blue))
        #expect(filled(elements[1], Vec2(95, 150)) && !filled(elements[1], Vec2(150, 150)))
    }

    @Test func createOutlinesFromText() throws {
        let editor = editor()
        editor.tool = .text
        drag(editor, Vec2(10, 10), Vec2(300, 60))
        let id = try #require(editor.drawing.allElements.first?.id)
        editor.setText("Ink", of: id)
        let before = try #require(editor.geometry.styleBounds(of: editor.drawing.allElements[0]))
        editor.select([id])
        editor.perform(.createTextOutlines)
        let outlined = editor.drawing.allElements[0]
        #expect(!outlined.hasEditableText && outlined.contours.count >= 3)
        let after = try #require(editor.geometry.bounds(of: outlined))
        #expect(before.insetBy(-1, -1).contains(after))
    }
}
