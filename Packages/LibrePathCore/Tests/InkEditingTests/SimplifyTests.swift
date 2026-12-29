import Foundation
import InkGeometry
import InkModel
import Testing
@testable import InkEditing

@MainActor @Suite struct SimplifyTests {
    /// A wavy line with far more anchors than it needs.
    private func wave(at y: Double = 100) -> Element {
        let path = PathData(points: (0..<150).map { Vec2(50 + Double($0) * 2, y + 30 * sin(Double($0) / 15)) })
        return Element(content: .path(path, Style(stroke: LineStyle(width: 2))))
    }

    private func editor(_ elements: [Element], tool: ToolKind = .select) -> (Editor, [ElementID]) {
        let editor = makeEditor()
        editor.tool = tool
        let ids = elements.map { editor.drawing.append($0) }
        editor.select(Set(ids))
        return (editor, ids)
    }

    private func anchors(_ editor: Editor, _ id: ElementID) -> Int {
        editor.drawing.find(id)?.contours.reduce(0) { $0 + $1.nodes.count } ?? 0
    }

    @Test func nothingChangesUntilTheSessionEnds() throws {
        let (editor, ids) = editor([wave()])
        editor.perform(.simplifyPath)
        let session = try #require(editor.simplifySession)
        #expect(session.anchorsBefore == 150)
        #expect(session.anchorsAfter < 20)
        #expect(anchors(editor, ids[0]) == 150)
        #expect(editor.preview.replacements[ids[0]]?.contours.first?.nodes.count == session.anchorsAfter)
        #expect(!editor.canUndo)

        editor.finishSimplifySession()
        #expect(anchors(editor, ids[0]) == session.anchorsAfter)
        #expect(editor.preview.isEmpty)
        #expect(editor.undoManager.undoActionName == "Simplify Path")
        editor.undo()
        #expect(anchors(editor, ids[0]) == 150)
        #expect(!editor.canUndo)
    }

    @Test func moreAmountMeansFewerAnchorsAndCancelKeepsAll() throws {
        let (editor, ids) = editor([wave()])
        editor.perform(.simplifyPath)
        editor.setSimplify(amount: 0)
        let fine = try #require(editor.simplifySession).anchorsAfter
        editor.setSimplify(amount: 100)
        let rough = try #require(editor.simplifySession).anchorsAfter
        #expect(rough < fine)
        editor.finishSimplifySession(apply: false)
        #expect(anchors(editor, ids[0]) == 150)
        #expect(editor.preview.isEmpty)
        #expect(!editor.canUndo)
    }

    @Test func undoOnlyEndsTheSession() {
        let (editor, ids) = editor([wave()])
        editor.perform(.nudge(Vec2(1, 0)))
        let moved = editor.drawing
        editor.perform(.simplifyPath)
        editor.undo()
        #expect(editor.simplifySession == nil)
        #expect(editor.drawing == moved)
        #expect(anchors(editor, ids[0]) == 150)
    }

    @Test func aTapElsewhereKeepsTheResultButAPinchDoesNotEndIt() {
        let (editor, ids) = editor([wave()])
        editor.perform(.simplifyPath)
        editor.pointer(.began, PointerEvent(Vec2(10, 10), device: .touch))
        editor.pointer(.cancelled, PointerEvent(Vec2(10, 10), device: .touch))
        #expect(editor.simplifySession != nil)
        #expect(!editor.preview.isEmpty)
        editor.tap(Vec2(10, 10))
        #expect(editor.simplifySession == nil)
        #expect(anchors(editor, ids[0]) < 20)
        #expect(editor.selection.elements == [ids[0]])
    }

    @Test func severalObjectsAndGroupsAreOneStep() {
        let (editor, ids) = editor([wave(), Element(content: .group([wave(at: 200), wave(at: 300)]))])
        editor.perform(.simplifyPath)
        #expect(editor.simplifySession?.anchorsBefore == 450)
        editor.finishSimplifySession()
        #expect(anchors(editor, ids[0]) < 20)
        #expect(editor.drawing.find(ids[1])?.children?.allSatisfy { $0.contours[0].nodes.count < 20 } == true)
        editor.undo()
        #expect(!editor.canUndo)
    }

    @Test func pickedAnchorsLimitTheStretch() {
        let (editor, ids) = editor([wave()], tool: .directSelect)
        editor.selectNodes([NodeRef(element: ids[0], node: 20), NodeRef(element: ids[0], node: 100)])
        let before = editor.drawing.find(ids[0])!.contours[0].nodes
        editor.perform(.simplifyPath)
        editor.finishSimplifySession()
        let after = editor.drawing.find(ids[0])!.contours[0].nodes
        #expect(after.count < 90)
        #expect(after.prefix(20) == before.prefix(20))
        #expect(after.suffix(49) == before.suffix(49))
        #expect(editor.selection.nodes.isEmpty)
    }

    @Test func aSimpleShapeIsLeftAloneAndSaysSo() {
        let (editor, ids) = editor([Element(content: .path(.rectangle(Rect(x: 50, y: 50, width: 90, height: 60)), Style()))])
        let before = editor.drawing.find(ids[0])
        editor.perform(.simplifyPath)
        #expect(editor.simplifySession?.isAlreadySimple == true)
        editor.finishSimplifySession()
        #expect(editor.drawing.find(ids[0]) == before)
        #expect(!editor.canUndo)
    }

    @Test func theStartingAmountDependsOnTheZoom() throws {
        let (editor, _) = editor([wave()])
        editor.perform(.simplifyPath)
        let near = try #require(editor.simplifySession).amount
        editor.finishSimplifySession(apply: false)
        editor.viewScale = 0.1
        editor.perform(.simplifyPath)
        #expect(try #require(editor.simplifySession).amount > near)
    }
}
