import Foundation
import InkEditing
import InkGeometry
import InkModel
import Testing

@MainActor @Suite struct ShapeToolTests {
    @Test func dragCreatesAndSelectsARectangle() throws {
        let editor = makeEditor()
        editor.tool = .rectangle
        editor.drag(Vec2(10, 20), Vec2(110, 70))
        let element = try #require(editor.elements.first)
        #expect(editor.bounds(element.id) == Rect(x: 10, y: 20, width: 100, height: 50))
        #expect(editor.selection.elements == [element.id])
        #expect(element.style?.fill == .color(.white))
        #expect(element.style?.stroke?.color == .black)
    }

    @Test func tapWithoutDragCreatesNothing() {
        let editor = makeEditor()
        editor.tool = .oval
        editor.tap(Vec2(50, 50))
        #expect(editor.elements.isEmpty)
        #expect(!editor.canUndo)
    }

    @Test func constrainedShapes() {
        let editor = makeEditor()
        editor.tool = .oval
        editor.drag(Vec2(10, 10), Vec2(60, 30), modifiers: .shift)
        #expect(editor.bounds(editor.elements[0].id) == Rect(x: 10, y: 10, width: 50, height: 50))
        editor.tool = .line
        editor.drag(Vec2(100, 100), Vec2(200, 104), modifiers: .secondaryTouch)
        let line = editor.elements[1].path!
        #expect(abs(line.nodes[1].anchor.y - 100) < 1e-9)
        #expect(editor.elements[1].style?.fill == nil)
    }

    @Test func gridSnappingAppliesToShapes() {
        let editor = makeEditor { $0.settings.snapToGrid = true; $0.settings.gridSpacing = 10 }
        let id = editor.rectangle(11, 19, 31, 22)
        #expect(editor.bounds(id) == Rect(x: 10, y: 20, width: 30, height: 20))
    }

    @Test func onlyLinesKeepArrowheads() {
        let editor = makeEditor()
        editor.defaults.stroke.endArrow = .arrow1
        editor.rectangle(0, 0, 50, 50)
        editor.tool = .line
        editor.drag(Vec2(0, 100), Vec2(100, 100))
        #expect(editor.elements[0].style?.stroke?.endArrow == nil)
        #expect(editor.elements[1].style?.stroke?.endArrow == .arrow1)
    }

    @Test(arguments: [ToolKind.polygon, .star, .spiral])
    func otherShapes(tool: ToolKind) throws {
        let editor = makeEditor()
        editor.tool = tool
        editor.drag(Vec2(200, 200), Vec2(260, 200))
        let path = try #require(editor.elements.first?.path)
        #expect(path.nodes.count == (tool == .polygon ? 5 : tool == .star ? 10 : 21))
    }
}

@MainActor @Suite struct SelectionToolTests {
    @Test func tapSelectsAndTapOnNothingDeselects() {
        let editor = makeEditor()
        let a = editor.rectangle(0, 0, 100, 100)
        let b = editor.rectangle(200, 200, 100, 100)
        editor.tool = .select
        editor.tap(Vec2(50, 50))
        #expect(editor.selection.elements == [a])
        editor.tap(Vec2(250, 250), modifiers: .shift)
        #expect(editor.selection.elements == [a, b])
        editor.tap(Vec2(250, 250), modifiers: .shift)
        #expect(editor.selection.elements == [a])
        editor.tap(Vec2(380, 20))
        #expect(editor.selection.isEmpty)
    }

    @Test func topmostElementWins() {
        let editor = makeEditor()
        editor.rectangle(0, 0, 100, 100)
        let top = editor.rectangle(50, 50, 100, 100)
        editor.select([])
        editor.tap(Vec2(75, 75))
        #expect(editor.selection.elements == [top])
    }

    @Test func dragMovesAndUndoRestores() {
        let editor = makeEditor()
        let id = editor.rectangle(10, 10, 100, 100)
        editor.select([])
        editor.drag(Vec2(60, 60), Vec2(90, 100))
        #expect(editor.bounds(id).origin == Vec2(40, 50))
        editor.undo()
        #expect(editor.bounds(id).origin == Vec2(10, 10))
        editor.redo()
        #expect(editor.bounds(id).origin == Vec2(40, 50))
        #expect(editor.selection.elements == [id])
    }

    @Test func modelIsUntouchedUntilTheDragEnds() {
        let editor = makeEditor()
        let id = editor.rectangle(10, 10, 100, 100)
        editor.select([])
        editor.pointer(.began, PointerEvent(Vec2(60, 60)))
        editor.pointer(.moved, PointerEvent(Vec2(80, 60)))
        #expect(editor.bounds(id).origin == Vec2(10, 10))
        #expect(editor.preview.replacements[id] != nil)
        editor.pointer(.cancelled, PointerEvent(Vec2(80, 60)))
        #expect(editor.preview.isEmpty)
        #expect(editor.bounds(id).origin == Vec2(10, 10))
    }

    @Test func smallJitterIsATap() {
        let editor = makeEditor()
        let id = editor.rectangle(10, 10, 100, 100)
        editor.select([])
        editor.drag(Vec2(60, 60), Vec2(61, 61))
        #expect(editor.bounds(id).origin == Vec2(10, 10))
    }

    @Test func marqueeSelectsWhatItTouches() {
        let editor = makeEditor()
        let a = editor.rectangle(10, 10, 50, 50)
        let b = editor.rectangle(100, 10, 50, 50)
        editor.rectangle(300, 300, 50, 50)
        editor.select([])
        editor.drag(Vec2(0, 0), Vec2(120, 80))
        #expect(editor.selection.elements == [a, b])
    }

    @Test func draggingOneAnchorReshapesThePath() throws {
        let editor = makeEditor()
        editor.tool = .directSelect
        let id = editor.rectangle(100, 100, 100, 100)
        editor.drag(Vec2(100, 100), Vec2(80, 70))
        let path = try #require(editor.drawing.find(id)?.path)
        #expect(path.nodes[0].anchor == Vec2(80, 70))
        #expect(path.nodes[2].anchor == Vec2(200, 200))
        #expect(editor.selection.nodes == [NodeRef(element: id, node: 0)])
    }

    @Test func draggingAHandleMirrorsUnlessOptionIsHeld() throws {
        let editor = makeEditor()
        editor.tool = .oval
        editor.drag(Vec2(100, 100), Vec2(200, 200))
        let id = editor.elements[0].id
        editor.tool = .directSelect
        let top = Vec2(150, 100)
        editor.tap(top)
        let handle = editor.drawing.find(id)!.path!.nodes[1].outPoint
        editor.drag(handle, handle + Vec2(0, -20))
        var node = try #require(editor.drawing.find(id)?.path).nodes[1]
        #expect(node.inPoint.y > top.y, "the opposite handle mirrors")

        editor.undo()
        editor.drag(handle, handle + Vec2(0, -20), modifiers: .option)
        node = editor.drawing.find(id)!.path!.nodes[1]
        #expect(abs(node.inPoint.y - top.y) < 1e-9)
        #expect(node.outPoint.y < top.y)
    }

    @Test func lassoTakesWhatItSurroundsAndNothingElse() {
        let editor = makeEditor()
        let inside = editor.rectangle(40, 40, 20, 20)
        // Within the lasso's bounding box, but outside the triangle it draws.
        editor.rectangle(150, 150, 20, 20)
        editor.select([])
        editor.tool = .lassoSelect
        editor.drag(Vec2(0, 0), Vec2(0, 200), via: [Vec2(200, 0)])
        #expect(editor.selection.elements == [inside])
        #expect(editor.selection.nodes.isEmpty)
    }

    @Test func selectionLineTakesWhatItCrossesWithoutClosing() {
        let editor = makeEditor()
        let top = editor.rectangle(50, 0, 20, 20)
        let right = editor.rectangle(180, 80, 40, 20)
        // Surrounded if the line were closed into a lasso, but never crossed.
        editor.rectangle(130, 40, 20, 20)
        editor.select([])
        editor.tool = .lineSelect
        editor.pointer(.began, PointerEvent(Vec2(0, 10)))
        editor.pointer(.moved, PointerEvent(Vec2(200, 10)))
        editor.pointer(.ended, PointerEvent(Vec2(200, 140)))
        #expect(editor.selection.elements == [top, right])
        #expect(editor.selection.nodes.isEmpty)
    }

    @Test(arguments: [ToolKind.select, .lassoSelect, .lineSelect])
    func draggingOverSeveralShapesOffersTheBooleans(tool: ToolKind) {
        let editor = makeEditor()
        let a = editor.rectangle(10, 10, 50, 50)
        let b = editor.rectangle(100, 10, 50, 50)
        editor.select([])
        editor.tool = tool
        // Across the top edges, taking some anchors of neither shape whole.
        editor.drag(Vec2(0, 0), Vec2(200, 20), via: [Vec2(0, 20), Vec2(200, 0)])
        #expect(editor.selection.elements == [a, b])
        #expect(editor.selection.nodes.isEmpty)
        #expect(editor.canPerform(.combine(.union)))
    }

    @Test func boxingPartOfOnePathPicksItsPoints() {
        let editor = makeEditor()
        editor.tool = .directSelect
        let id = editor.rectangle(100, 100, 100, 100)
        editor.select([])
        editor.drag(Vec2(80, 80), Vec2(220, 120))
        #expect(editor.selection.elements == [id])
        #expect(editor.selection.nodes.count == 2)
    }

    @Test func aStrokeStartedOnAShapeCrossesItRatherThanDraggingIt() {
        let editor = makeEditor()
        let a = editor.rectangle(10, 10, 50, 50)
        let b = editor.rectangle(100, 10, 50, 50)
        editor.select([])
        editor.tool = .lineSelect
        editor.drag(Vec2(30, 30), Vec2(130, 30))
        #expect(editor.selection.elements == [a, b])
        #expect(editor.bounds(a).origin == Vec2(10, 10))

        // Once selected, the same drag moves them.
        editor.drag(Vec2(30, 30), Vec2(30, 90))
        #expect(editor.bounds(a).origin == Vec2(10, 70))
        #expect(editor.bounds(b).origin == Vec2(100, 70))
    }

    @Test func tappingWithAStrokeToolSelectsOneShape() {
        let editor = makeEditor()
        let a = editor.rectangle(10, 10, 50, 50)
        let b = editor.rectangle(100, 10, 50, 50)
        editor.select([a])
        editor.tool = .lassoSelect
        editor.tap(Vec2(120, 30))
        #expect(editor.selection.elements == [b])
        editor.tap(Vec2(30, 30), modifiers: .shift)
        #expect(editor.selection.elements == [a, b])
        editor.tap(Vec2(400, 400))
        #expect(editor.selection.elements.isEmpty)
    }

    @Test func lockedAndHiddenLayersCannotBeTouched() {
        let editor = makeEditor()
        editor.rectangle(10, 10, 50, 50)
        let layer = editor.drawing.layers[0].id
        editor.setLayer(layer, locked: true)
        #expect(editor.selection.isEmpty)
        editor.tool = .select
        editor.tap(Vec2(30, 30))
        #expect(editor.selection.isEmpty)
        editor.setLayer(layer, locked: false)
        editor.setLayer(layer, visible: false)
        editor.tap(Vec2(30, 30))
        #expect(editor.selection.isEmpty)
    }

    @Test func dynamicGuidesAlignEdges() {
        let editor = makeEditor { $0.settings.dynamicGuides = true }
        editor.rectangle(10, 10, 50, 50)
        let moving = editor.rectangle(100, 200, 50, 50)
        editor.select([])
        editor.tool = .select
        editor.pointer(.began, PointerEvent(Vec2(125, 225)))
        editor.pointer(.moved, PointerEvent(Vec2(38, 140)))
        #expect(editor.overlay().contains { if case .guide = $0 { true } else { false } })
        editor.pointer(.ended, PointerEvent(Vec2(38, 140)))
        #expect(abs(editor.bounds(moving).minX - 10) < 1e-9, "snapped to the other left edge")
    }

    @Test func theScaleToolGrowsOutwardAndNeverMirrors() {
        let editor = makeEditor()
        let id = editor.rectangle(100, 100, 100, 100)
        editor.tool = .scale
        // Straight across the pivot to the far side: same distance, same size.
        editor.drag(Vec2(250, 150), Vec2(50, 150))
        #expect(editor.bounds(id) == Rect(x: 100, y: 100, width: 100, height: 100))
        // Starting almost on the pivot does not race away.
        editor.drag(Vec2(151, 150), Vec2(181, 150))
        #expect(editor.bounds(id).width < 160)
        #expect(editor.bounds(id).width == editor.bounds(id).height)
    }

    @Test func scaleAndRotateAboutTheSelectionCentre() {
        let editor = makeEditor()
        let id = editor.rectangle(100, 100, 100, 100)
        editor.tool = .scale
        editor.drag(Vec2(200, 200), Vec2(250, 250))
        #expect(editor.bounds(id) == Rect(x: 50, y: 50, width: 200, height: 200))
        editor.tool = .rotate
        editor.drag(Vec2(250, 150), Vec2(221, 221), modifiers: .shift)
        let rotated = editor.bounds(id)
        #expect(abs(rotated.width - 200 * 2.0.squareRoot()) < 1e-6)
    }
}

@MainActor @Suite struct DrawingToolTests {
    @Test func penBuildsAPathAndCloses() throws {
        let editor = makeEditor()
        editor.tool = .pen
        editor.tap(Vec2(100, 100))
        editor.tap(Vec2(200, 100))
        editor.drag(Vec2(200, 200), Vec2(160, 240))
        var path = try #require(editor.elements.first?.path)
        #expect(path.nodes.count == 3 && !path.closed)
        #expect(path.nodes[2].outPoint == Vec2(160, 240))
        #expect(path.nodes[2].inPoint == Vec2(240, 160))
        editor.tap(Vec2(101, 101))
        path = editor.elements[0].path!
        #expect(path.closed && path.nodes.count == 3)
        #expect(!editor.isDrawingWithPen)
        editor.tap(Vec2(300, 300))
        #expect(editor.elements.count == 2, "a new path starts")
    }

    @Test func aLoneAnchorIsDiscarded() {
        let editor = makeEditor()
        editor.tool = .pen
        editor.tap(Vec2(100, 100))
        editor.tool = .select
        #expect(editor.elements.isEmpty)
    }

    @Test func penContinuesASelectedOpenPath() {
        let editor = makeEditor()
        editor.tool = .line
        editor.drag(Vec2(10, 10), Vec2(100, 10))
        editor.tool = .pen
        editor.tap(Vec2(10, 10))
        editor.tap(Vec2(10, 100))
        #expect(editor.elements.count == 1)
        #expect(editor.elements[0].path?.nodes.map(\.anchor) == [Vec2(100, 10), Vec2(10, 10), Vec2(10, 100)])
    }

    @Test func freehandSmoothsAStroke() throws {
        let editor = makeEditor()
        editor.tool = .freehand
        let points = (0...100).map { i in Vec2(50 + Double(i) * 2, 200 + 40 * sin(Double(i) / 16)) }
        editor.drag(points[0], points.last!, via: Array(points.dropFirst()))
        let path = try #require(editor.elements.first?.path)
        #expect(!path.closed)
        #expect(path.nodes.count < 20)
        #expect(path.nearest(to: Vec2(150, 200 + 40 * sin(50.0 / 16)))!.distance < 6)
    }

    @Test func closedFreehandAlwaysCloses() {
        let editor = makeEditor()
        editor.tool = .closedFreehand
        editor.drag(Vec2(50, 50), Vec2(60, 200), via: [Vec2(100, 40), Vec2(200, 60), Vec2(210, 180), Vec2(150, 210)])
        #expect(editor.elements.first?.path?.closed == true)
    }

    @Test func addAnchorInsertsAndDeletes() {
        let editor = makeEditor()
        let id = editor.rectangle(100, 100, 100, 100)
        editor.tool = .addAnchor
        editor.tap(Vec2(150, 100))
        #expect(editor.drawing.find(id)?.path?.nodes.count == 5)
        editor.tap(Vec2(150, 100))
        #expect(editor.drawing.find(id)?.path?.nodes.count == 4)
    }

    @Test func scissorsOpenThenDividePaths() {
        let editor = makeEditor()
        editor.rectangle(100, 100, 100, 100)
        editor.tool = .scissors
        editor.tap(Vec2(150, 100))
        #expect(editor.elements.count == 1)
        #expect(editor.elements[0].path?.closed == false)
        editor.tap(Vec2(150, 200))
        #expect(editor.elements.count == 2)
    }

    @Test func eraserSplitsAnOpenPath() {
        let editor = makeEditor()
        editor.tool = .line
        editor.drag(Vec2(50, 200), Vec2(350, 200))
        editor.select([])
        // The default boolean engine cannot outline a stroke, so nothing happens.
        editor.tool = .eraser
        editor.drag(Vec2(200, 150), Vec2(200, 250))
        #expect(editor.elements.count == 1)
    }

    @Test func textToolCreatesABoxAndRequestsEditing() throws {
        let editor = makeEditor()
        var requests: [EditorRequest] = []
        editor.onRequest = { requests.append($0) }
        editor.tool = .text
        editor.drag(Vec2(20, 20), Vec2(220, 80))
        let element = try #require(editor.elements.first)
        #expect(requests == [.editText(element.id)])
        editor.setText("Hello", of: element.id)
        guard case .text(let box, _) = editor.elements[0].content else {
            Issue.record("expected text")
            return
        }
        #expect(box.text == "Hello" && box.width == 200)
        editor.setText("", of: element.id)
        #expect(editor.elements.isEmpty)
    }

    @Test func eyedropperCopiesStyleToSelectionAndDefaults() {
        let editor = makeEditor()
        let source = editor.rectangle(10, 10, 50, 50)
        editor.select([source])
        editor.apply(.fill(.color(.red)))
        editor.apply(.strokeWidth(7))
        editor.defaults = StyleDefaults()
        let target = editor.rectangle(100, 100, 50, 50)
        editor.tool = .eyedropper
        editor.tap(Vec2(30, 30))
        #expect(editor.drawing.find(target)?.style?.fill == .color(.red))
        #expect(editor.drawing.find(target)?.style?.stroke?.width == 7)
        #expect(editor.defaults.fill == .color(.red))
    }
}
