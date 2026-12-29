import InkGeometry
import Testing
@testable import InkEditing
@testable import InkModel

/// Working on the parts of a group.
@MainActor @Suite struct FocusTests {
    private func box(_ x: Double, _ y: Double, _ size: Double = 40) -> Element {
        Element(content: .path(.rectangle(Rect(x: x, y: y, width: size, height: size)), Style(fill: .color(.black))))
    }

    /// A lone box at 300, and a group of a box at 50 and a group of boxes at 100 and 150.
    private func nested() -> (editor: Editor, outer: ElementID, inner: ElementID) {
        let editor = makeEditor()
        editor.drawing.append(box(300, 300))
        let outer = editor.drawing.append(Element(content: .group([box(50, 50), Element(content: .group([box(100, 50), box(150, 50)]))])))
        return (editor, outer, editor.drawing.find(outer)!.children![1].id)
    }

    private func parts(_ editor: Editor, _ id: ElementID) -> [Element] { editor.drawing.find(id)?.children ?? [] }

    @Test func aDoubleTapGoesInOneLevelAtATime() {
        let (editor, outer, inner) = nested()
        editor.tap(Vec2(120, 70))
        #expect(editor.selection.elements == [outer] && editor.focus == nil)
        editor.tap(Vec2(120, 70), count: 2)
        #expect(editor.focus == outer && editor.selection.elements == [inner])
        editor.tap(Vec2(120, 70), count: 2)
        #expect(editor.focus == inner && editor.selection.elements == [parts(editor, inner)[0].id])
        #expect(editor.focusPath.map(\.id) == [outer, inner])
        #expect(!editor.canUndo)
    }

    @Test func whatIsAroundIsOutOfReach() {
        let (editor, _, inner) = nested()
        editor.enter(inner)
        #expect(editor.pickElement(at: Vec2(320, 320)) == nil && editor.pickElement(at: Vec2(70, 70)) == nil)
        editor.drag(Vec2(10, 10), Vec2(390, 390))
        #expect(editor.selection.elements == Set(parts(editor, inner).map(\.id)))
        editor.perform(.selectNone)
        editor.perform(.selectAll)
        #expect(editor.selection.elements == Set(parts(editor, inner).map(\.id)))
        #expect(editor.focus == inner)
    }

    @Test func aDoubleTapBesideGoesOut() {
        let (editor, outer, inner) = nested()
        editor.enter(inner)
        // Another part of the outer group is one level up.
        editor.tap(Vec2(70, 70), count: 2)
        #expect(editor.focus == outer && editor.selection.elements == [parts(editor, outer)[0].id])
        editor.tap(Vec2(20, 300), count: 2)
        #expect(editor.focus == nil && editor.selection.isEmpty)
        editor.enter(inner)
        editor.leaveFocus()
        #expect(editor.focus == outer && editor.selection.elements == [inner])
        editor.leaveFocus()
        #expect(editor.focus == nil && editor.selection.elements == [outer])
    }

    @Test func partsAreMovedAndArrangedInTheirGroup() {
        let (editor, outer, inner) = nested()
        editor.enter(inner)
        let ids = parts(editor, inner).map(\.id)
        editor.drag(Vec2(120, 70), Vec2(120, 170))
        #expect(editor.bounds(ids[0]).minY == 150 && editor.bounds(ids[1]).minY == 50)
        editor.perform(.bringToFront)
        #expect(parts(editor, inner).map(\.id) == ids.reversed())
        editor.perform(.duplicate)
        #expect(parts(editor, inner).count == 3 && editor.focus == inner)
        editor.perform(.selectAll)
        editor.perform(.align(.top))
        #expect(Set(parts(editor, inner).map { editor.bounds($0.id).minY }) == [50])
        editor.perform(.group)
        #expect(parts(editor, inner).count == 1 && editor.selection.count == 1)
        editor.perform(.ungroup)
        #expect(parts(editor, inner).count == 3)
        #expect(editor.elements.count == 2 && parts(editor, outer).count == 2)
        while editor.canUndo { editor.undo() }
        #expect(parts(editor, inner).map(\.id) == ids && editor.bounds(ids[0]).minY == 50)
    }

    @Test func whatIsDrawnJoinsTheGroup() {
        let (editor, _, inner) = nested()
        editor.enter(inner)
        editor.tool = .rectangle
        editor.drag(Vec2(200, 200), Vec2(240, 240))
        #expect(parts(editor, inner).count == 3 && editor.elements.count == 2)
        #expect(editor.selection.elements == [parts(editor, inner)[2].id])
        editor.paste([box(10, 10)])
        #expect(parts(editor, inner).count == 4)
        editor.tool = .select
        editor.drag(Vec2(30, 30), Vec2(60, 200), modifiers: .option)
        #expect(parts(editor, inner).count == 5 && editor.elements.count == 2)
    }

    @Test func deletingEveryPartTakesTheGroupAlong() {
        let (editor, outer, inner) = nested()
        editor.enter(inner)
        editor.perform(.selectAll)
        editor.perform(.delete)
        #expect(editor.focus == nil && editor.drawing.find(inner) == nil && parts(editor, outer).count == 1)
        editor.undo()
        #expect(parts(editor, inner).count == 2)
    }

    @Test func undoingWhatWasDoneOutsideGoesOut() {
        let (editor, outer, _) = nested()
        editor.select([outer])
        editor.perform(.nudge(Vec2(5, 0)))
        editor.focusOnSelection()
        #expect(editor.focus == outer)
        editor.undo()
        #expect(editor.focus == nil && editor.selection.elements == [outer])
    }

    @Test func otherLayersAndNewDrawingsGoOut() {
        let (editor, outer, _) = nested()
        editor.enter(outer)
        editor.addLayer()
        #expect(editor.focus == nil && editor.drawing.layers[0].elements.count == 2)
        editor.enter(outer)
        #expect(editor.drawing.activeLayerID == editor.drawing.layers[0].id)
        editor.duplicateLayer(editor.drawing.layers[0].id)
        #expect(editor.drawing.layers[1].elements.count == 2 && editor.focus == nil)
        editor.enter(outer)
        editor.setLayer(editor.drawing.layers[0].id, locked: true)
        #expect(editor.focus == nil)
        editor.load(Drawing(size: Size2(100, 100)))
        #expect(editor.focus == nil)
    }

    @Test func aGroupInAGroupOfItsOwnIsPassedThrough() {
        let editor = makeEditor()
        let id = editor.drawing.append(Element(content: .group([Element(content: .group([box(50, 50), box(100, 50)]))])))
        editor.enter(id)
        #expect(editor.focus == parts(editor, id)[0].id)
        editor.leaveFocus()
        #expect(editor.focus == nil && editor.selection.elements == [id])
    }

    @Test func copiesInAMirrorStandForTheirPart() {
        let editor = makeEditor()
        let mirror = Replicator(.symmetry(origin: Vec2(200, 200), angle: .pi / 2, order: 1, reflect: true))
        let id = editor.drawing.append(Element(content: .replica(mirror, [box(50, 50), box(50, 150)])))
        editor.enter(id)
        editor.tap(Vec2(330, 70))
        #expect(editor.selection.elements == [parts(editor, id)[0].id])
        editor.perform(.duplicate)
        #expect(parts(editor, id).count == 3 && editor.drawing.find(id)?.replicator == mirror)
    }

    @Test func partsAreRepeatedAndBuiltInTheirGroup() {
        let (editor, _, inner) = nested()
        editor.enter(inner)
        editor.select([parts(editor, inner)[0].id])
        editor.tool = .repeating
        editor.finishReplicaSession(apply: true)
        #expect(parts(editor, inner).count == 4 && editor.elements.count == 2)
    }

    @Test func aDoubleTapOnACompoundPathTakesOneOutline() {
        let editor = makeEditor()
        let id = editor.drawing.append(Element(content: .compoundPath(
            [.rectangle(Rect(x: 50, y: 50, width: 100, height: 100)), .rectangle(Rect(x: 200, y: 50, width: 60, height: 60))],
            Style(fill: .color(.black)))))
        editor.tap(Vec2(230, 80), count: 2)
        #expect(editor.tool == .directSelect && editor.selection.nodes.count == 4)
        #expect(editor.selection.nodes.allSatisfy { $0.element == id && $0.contour == 1 })
    }

    @Test func effectsCanBeAppliedForGoodWhileTheyAreSetUp() {
        let editor = makeEditor()
        let id = editor.drawing.append(box(50, 50))
        editor.select([id])
        editor.addEffect(.warp)
        editor.setEffect(.warp(Warp(.arc, bend: 0.5)))
        let shown = editor.geometry.resolved(editor.element(of: editor.effectSession!)!).contours
        editor.applyEffects()
        #expect(editor.effectSession == nil && editor.tool == .select)
        #expect(editor.singleSelection?.effects == nil && editor.elements.count == 1)
        #expect(editor.elements[0].contours != box(50, 50).contours && editor.elements[0].contours.count == shown.count)
        editor.undo()
        #expect(editor.elements[0].effects != nil)
    }

    /// Where controls beside the selection keep clear of.
    @Test func theOutlineTakesInTheTurningKnob() throws {
        let editor = makeEditor()
        #expect(editor.selectionOutline.isEmpty)
        editor.drawing.append(box(100, 100))
        editor.tap(Vec2(120, 120))
        let ys = editor.selectionOutline.map(\.y)
        #expect(try #require(ys.min()) <= 100)
        #expect(try #require(ys.max()) > 140)
    }

    @Test func aTapIsNoMoveButADragIs() {
        let editor = makeEditor()
        editor.drawing.append(box(100, 100))
        editor.pointer(.began, PointerEvent(Vec2(120, 120)))
        #expect(!editor.isMoving)
        editor.pointer(.moved, PointerEvent(Vec2(180, 120)))
        #expect(editor.isMoving)
        editor.pointer(.ended, PointerEvent(Vec2(180, 120)))
        #expect(!editor.isMoving)
    }
}
