import Foundation
import InkGeometry
import InkModel
import Testing
@testable import InkEditing

@MainActor @Suite struct ShapeBuilderTests {
    private let red = Fill.color(InkColor(red: 1, green: 0, blue: 0)), blue = Fill.color(InkColor(red: 0, green: 0, blue: 1))

    private func circle(_ x: Double, _ fill: Fill) -> Element {
        Element(content: .path(.oval(in: Rect(x: x, y: 100, width: 100, height: 100)), Style(fill: fill)))
    }

    /// Two circles that overlap between x 160 and 200.
    private func circles() -> (Editor, [ElementID]) {
        let editor = makeEditor()
        let ids = [editor.drawing.append(circle(100, red)), editor.drawing.append(circle(160, blue))]
        editor.select(Set(ids))
        editor.tool = .shapeBuilder
        return (editor, ids)
    }

    private func regions(_ editor: Editor) -> [RegionState] {
        editor.overlay().compactMap { if case .region(_, let state) = $0 { state } else { nil } }
    }

    @Test func overlappingShapesAreTakenApart() throws {
        let (editor, _) = circles()
        #expect(try #require(editor.shapeBuilder).areaCount == 3)
        #expect(regions(editor) == [.idle, .idle, .idle])
        #expect(editor.actionBar == nil)
        #expect(!editor.canUndo)
    }

    @Test func aDragAcrossJoinsWhatItPasses() throws {
        let (editor, ids) = circles()
        let before = editor.drawing
        editor.drag(Vec2(120, 150), Vec2(240, 150))
        #expect(regions(editor) == [.joined, .joined, .joined])
        #expect(editor.drawing == before)
        #expect(editor.preview.additions.count == 1)
        editor.finishShapeBuilder()
        #expect(editor.elements.count == 1)
        let shape = try #require(editor.elements.first)
        #expect(!ids.contains(shape.id))
        // The look comes from where the drag started.
        #expect(shape.style?.fill == red)
        #expect(shape.contours.count == 1 && shape.contours[0].nodes.count == 8)
        #expect(editor.selection.elements == [shape.id])
        editor.undo()
        #expect(editor.drawing.layers == before.layers)
        #expect(!editor.canUndo)
    }

    @Test func partsThatWereNotTouchedStayInTheirShapes() throws {
        let (editor, ids) = circles()
        // The left crescent and the lens become one; the right circle loses the lens.
        editor.drag(Vec2(120, 150), Vec2(180, 150))
        editor.finishShapeBuilder()
        #expect(editor.drawing.find(ids[0]) == nil)
        let right = try #require(editor.drawing.find(ids[1]))
        #expect(right.style?.fill == blue)
        #expect(!right.path!.contains(Vec2(180, 150)) && right.path!.contains(Vec2(230, 150)))
        #expect(editor.elements.count == 2)
    }

    @Test func removingAnAreaCutsItOutOfEveryShape() throws {
        let (editor, ids) = circles()
        editor.setBuilderRemoves(true)
        editor.tap(Vec2(180, 150))
        #expect(regions(editor).count { $0 == .removed } == 1)
        editor.finishShapeBuilder()
        for id in ids { #expect(try !#require(editor.drawing.find(id)).path!.contains(Vec2(180, 150))) }
        #expect(editor.elements.count == 2)
    }

    @Test func optionTurnsADragAround() {
        let (editor, _) = circles()
        editor.drag(Vec2(120, 150), Vec2(240, 150), modifiers: .option)
        #expect(regions(editor) == [.removed, .removed, .removed])
        // A tap brings an area back.
        editor.tap(Vec2(120, 150))
        #expect(regions(editor).count { $0 == .idle } == 1)
    }

    @Test func aTapMakesAShapeOfItsOwnAndASecondTapDoesNot() {
        let (editor, ids) = circles()
        editor.tap(Vec2(180, 150))
        #expect(editor.shapeBuilder?.touched == true)
        editor.tap(Vec2(180, 150))
        #expect(editor.shapeBuilder?.touched == false)
        editor.tap(Vec2(180, 150))
        editor.finishShapeBuilder()
        #expect(editor.elements.count == 3)
        #expect(ids.allSatisfy { editor.drawing.find($0) != nil })
        // Taken from the shape on top.
        #expect(editor.selectedElements.first?.style?.fill == blue)
    }

    @Test func undoAndCancelDropWhatWasBuilt() {
        let (editor, _) = circles()
        let before = editor.drawing
        editor.drag(Vec2(120, 150), Vec2(240, 150))
        editor.undo()
        #expect(editor.shapeBuilder?.touched == false)
        #expect(editor.drawing == before)
        editor.drag(Vec2(120, 150), Vec2(240, 150))
        editor.closeShapeBuilder(apply: false)
        #expect(editor.drawing == before)
        #expect(editor.tool == .select)
        #expect(editor.preview.isEmpty)
    }

    @Test func aPinchKeepsWhatWasBuilt() {
        let (editor, _) = circles()
        editor.drag(Vec2(120, 150), Vec2(180, 150))
        let before = editor.shapeBuilder
        editor.pointer(.began, PointerEvent(Vec2(230, 150), device: .touch))
        editor.pointer(.cancelled, PointerEvent(Vec2(230, 150), device: .touch))
        #expect(editor.shapeBuilder == before)
        #expect(!editor.preview.isEmpty)
    }

    @Test func withoutASelectionTheOverlappingShapesOfTheLayerAreUsed() {
        let editor = makeEditor()
        for x in [100.0, 160, 290] { editor.drawing.append(circle(x, red)) }
        editor.tool = .shapeBuilder
        #expect(editor.shapeBuilder?.sources.count == 2)
        // The one apart can be brought in.
        editor.tap(Vec2(340, 150))
        #expect(editor.shapeBuilder?.sources.count == 3)
    }

    @Test func aLineDividesAShape() throws {
        let editor = makeEditor()
        let id = editor.drawing.append(circle(100, red))
        let line = editor.drawing.append(Element(content: .path(.line(from: Vec2(150, 50), to: Vec2(150, 250)), Style(stroke: LineStyle()))))
        editor.select([id, line])
        editor.tool = .shapeBuilder
        #expect(editor.shapeBuilder?.areaCount == 2)
        editor.tap(Vec2(120, 150))
        editor.finishShapeBuilder()
        #expect(editor.elements.count == 3)
        #expect(editor.drawing.find(line) != nil)
    }

    @Test func otherChangesStartOver() {
        let (editor, _) = circles()
        editor.apply(.opacity(0.5))
        #expect(editor.shapeBuilder?.sources.allSatisfy { $0.opacity == 0.5 } == true)
        editor.perform(.delete)
        #expect(editor.shapeBuilder == nil)
        #expect(editor.elements.isEmpty)
    }

    @Test func aNewColourKeepsWhatWasBuilt() {
        let (editor, _) = circles()
        editor.joinAllAreas()
        editor.apply(.fill(blue))
        #expect(editor.elements.count == 1)
        #expect(editor.elements.first?.style?.fill == blue)
        #expect(editor.shapeBuilder?.areaCount == 1)
    }

    @Test func manyShapesAreTakenApartQuickly() {
        let editor = makeEditor()
        for x in 0..<20 { for y in 0..<20 {
            editor.drawing.append(Element(content: .path(.oval(in: Rect(x: Double(x) * 20, y: Double(y) * 20, width: 26, height: 26)), Style(fill: red))))
        } }
        let start = ContinuousClock.now
        editor.tool = .shapeBuilder
        #expect(editor.shapeBuilder != nil)
        #expect(ContinuousClock.now - start < .seconds(3))
        let join = ContinuousClock.now
        editor.joinAllAreas()
        #expect(ContinuousClock.now - join < .seconds(1))
        #expect(editor.preview.additions.count == 1)
    }
}
