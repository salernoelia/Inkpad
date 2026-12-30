import Foundation
import InkEditing
import InkGeometry
import InkModel
import Testing

@MainActor @Suite struct CommandTests {
    /// Three rectangles, all selected.
    private func three() -> (Editor, [ElementID]) {
        let editor = makeEditor()
        let ids = [editor.rectangle(10, 10, 20, 20), editor.rectangle(50, 60, 40, 40), editor.rectangle(200, 30, 20, 60)]
        editor.select(Set(ids))
        return (editor, ids)
    }

    @Test func deleteDuplicateAndTransformAgain() {
        let (editor, ids) = three()
        editor.perform(.duplicate)
        #expect(editor.elements.count == 6)
        #expect(editor.selection.count == 3)
        #expect(editor.selection.elements.isDisjoint(with: ids))
        editor.perform(.delete)
        #expect(editor.elements.count == 3)

        editor.select([ids[0]])
        editor.perform(.nudge(Vec2(5, 0)))
        editor.perform(.duplicateAndTransformAgain)
        #expect(editor.bounds(editor.selection.elements.first!).minX == 20)
        editor.perform(.transformAgain)
        #expect(editor.bounds(editor.selection.elements.first!).minX == 25)
    }

    @Test func theSelectionTakesATypedFrame() {
        let (editor, ids) = three()
        editor.select([ids[1]])
        editor.setSelectionFrame(Rect(x: 5, y: 6, width: 80, height: 20))
        #expect(editor.selectionBounds == Rect(x: 5, y: 6, width: 80, height: 20))
        editor.undo()
        #expect(editor.selectionBounds == Rect(x: 50, y: 60, width: 40, height: 40))
        // Nothing can be shrunk away to where it could not be stretched again.
        editor.setSelectionFrame(Rect(x: 50, y: 60, width: 0, height: 40))
        #expect(editor.selectionBounds?.width == 40)
    }

    @Test func aRightClickSelectsWhatIsUnderIt() {
        let (editor, ids) = three()
        editor.selectForMenu(at: Vec2(20, 20))
        #expect(editor.selection.elements == Set(ids))
        editor.select([ids[1]])
        editor.selectForMenu(at: Vec2(20, 20))
        #expect(editor.selection.elements == [ids[0]])
        editor.selectForMenu(at: Vec2(150, 200))
        #expect(editor.selection.isEmpty)
    }

    @Test func zOrder() {
        let (editor, ids) = three()
        func order() -> [ElementID] { editor.elements.map(\.id) }
        editor.select([ids[0]])
        editor.perform(.bringForward)
        #expect(order() == [ids[1], ids[0], ids[2]])
        editor.perform(.bringToFront)
        #expect(order() == [ids[1], ids[2], ids[0]])
        editor.perform(.sendBackward)
        #expect(order() == [ids[1], ids[0], ids[2]])
        editor.perform(.sendToBack)
        #expect(order() == [ids[0], ids[1], ids[2]])
        editor.select([ids[0], ids[1]])
        editor.perform(.bringForward)
        #expect(order() == [ids[2], ids[0], ids[1]])
    }

    @Test(arguments: AlignmentEdge.allCases)
    func alignment(edge: AlignmentEdge) {
        let (editor, ids) = three()
        editor.perform(.align(edge))
        let bounds = ids.map { editor.bounds($0) }
        let values = bounds.map { rect -> Double in
            switch edge {
            case .left: rect.minX
            case .center: rect.midX
            case .right: rect.maxX
            case .top: rect.minY
            case .middle: rect.midY
            case .bottom: rect.maxY
            }
        }
        #expect(values.allSatisfy { abs($0 - values[0]) < 1e-9 })
    }

    @Test func distributeSpacesCentres() {
        let (editor, ids) = three()
        editor.perform(.distribute(.horizontal))
        let centres = ids.map { editor.bounds($0).midX }.sorted()
        #expect(abs((centres[1] - centres[0]) - (centres[2] - centres[1])) < 1e-9)
    }

    @Test func flipMirrorsAboutTheSelection() {
        let (editor, ids) = three()
        editor.perform(.flip(.horizontal))
        #expect(editor.bounds(ids[0]).maxX == 220)
        #expect(editor.bounds(ids[2]).minX == 10)
    }

    @Test func groupAndUngroup() {
        let (editor, ids) = three()
        editor.select([ids[0], ids[1]])
        editor.perform(.group)
        #expect(editor.elements.count == 2)
        #expect(editor.elements[0].isGroup, "takes the place of the topmost member")
        #expect(editor.elements[1].id == ids[2])
        #expect(!editor.canPerform(.group))
        editor.perform(.ungroup)
        #expect(editor.elements.count == 3)
        #expect(editor.selection.count == 2)
    }

    @Test func compoundPaths() {
        let (editor, ids) = three()
        editor.perform(.makeCompoundPath)
        #expect(editor.elements.count == 1)
        #expect(editor.elements[0].contours.count == 3)
        editor.perform(.releaseCompoundPath)
        #expect(editor.elements.count == 3)
        #expect(editor.elements.allSatisfy { $0.path != nil })
        _ = ids
    }

    /// What a traced picture is made of: a group of compound paths.
    @Test func separatingLooseParts() {
        func square(_ x: Double, _ y: Double, _ size: Double, hole: Bool = false) -> PathData {
            let path = PathData(points: [Vec2(x, y), Vec2(x + size, y), Vec2(x + size, y + size), Vec2(x, y + size)],
                                closed: true)
            return hole ? path.reversed() : path
        }
        let style = Style(fill: .color(.black))
        // A ring with an island in its hole, and a square beside it.
        let shapes = [square(0, 0, 100), square(10, 10, 80, hole: true), square(30, 30, 20), square(200, 0, 40)]
        let group = Element(content: .group([Element(content: .compoundPath(shapes, style)),
                                             Element(content: .group([Element(content: .path(square(0, 200, 10), style))]))]))
        var drawing = Drawing(size: Size2(400, 400))
        let id = drawing.append(group)
        let editor = Editor(drawing: drawing)
        editor.select([id])
        editor.perform(.separateParts)

        #expect(editor.elements.map(\.contours.count) == [2, 1, 1, 1])
        #expect(editor.selection.elements == Set(editor.elements.map(\.id)))
        #expect(Set(editor.elements.map(\.id)).count == 4)
        #expect(!editor.canPerform(.separateParts) || editor.elements.count == 4)
        editor.undo()
        #expect(editor.elements.count == 1 && editor.elements[0].isGroup)
    }

    @Test func masks() {
        let (editor, ids) = three()
        editor.perform(.makeMask)
        #expect(editor.elements.count == 1)
        #expect(editor.elements[0].style?.masked?.count == 2)
        editor.perform(.releaseMask)
        #expect(editor.elements.count == 3)
        #expect(editor.elements.last?.style?.masked == nil)
        #expect(editor.bounds(editor.elements.last!.id) == Rect(x: 200, y: 30, width: 20, height: 60))
        _ = ids
    }

    @Test func pathCommands() {
        let editor = makeEditor()
        editor.tool = .line
        editor.drag(Vec2(10, 10), Vec2(100, 10))
        editor.drag(Vec2(101, 10), Vec2(100, 100))
        editor.select(Set(editor.elements.map(\.id)))
        editor.perform(.joinPaths)
        #expect(editor.elements.count == 1)
        #expect(editor.elements[0].path?.nodes.count == 3)
        editor.perform(.addAnchors)
        #expect(editor.elements[0].path?.nodes.count == 5)
        let first = editor.elements[0].path!.nodes[0].anchor
        editor.perform(.reversePathDirection)
        #expect(editor.elements[0].path?.nodes.last?.anchor == first)
        editor.perform(.joinPaths)
        #expect(editor.elements[0].path?.closed == true)
        editor.selectNodes([NodeRef(element: editor.elements[0].id, node: 1)])
        editor.perform(.deleteAnchors)
        #expect(editor.elements[0].path?.nodes.count == 4)
    }

    @Test func placingTextOnAPathAndOutlining() {
        let editor = makeEditor()
        editor.tool = .oval
        editor.drag(Vec2(100, 100), Vec2(300, 300))
        editor.tool = .text
        editor.drag(Vec2(10, 10), Vec2(200, 40))
        editor.setText("Around", of: editor.elements[1].id)
        editor.select(Set(editor.elements.map(\.id)))
        #expect(editor.canPerform(.placeTextOnPath))
        editor.perform(.placeTextOnPath)
        #expect(editor.elements.count == 1)
        guard case .textOnPath(_, let run, _) = editor.elements[0].content else {
            Issue.record("expected text on path")
            return
        }
        #expect(run.text == "Around")
        editor.perform(.createTextOutlines)
        #expect(editor.elements[0].contours.count == 6)
    }

    @Test func colorCommands() {
        let (editor, ids) = three()
        editor.select([ids[0]])
        editor.apply(.fill(.color(.black)))
        editor.select([ids[2]])
        editor.apply(.fill(.color(.white)))
        editor.select(Set(ids))
        editor.perform(.blendColors(.horizontal))
        #expect(editor.drawing.find(ids[1])?.style?.fill?.color?.hexString == "#808080")
        editor.perform(.invertColors)
        #expect(editor.drawing.find(ids[0])?.style?.fill?.color?.hexString == "#ffffff")
    }

    @Test func liveColorAdjustmentDoesNotCompound() {
        let (editor, ids) = three()
        editor.apply(.fill(.color(.red)))
        editor.previewColorAdjustment { $0.adjusting(hue: 0.5, saturation: 0, brightness: 0) }
        editor.previewColorAdjustment { $0.adjusting(hue: 1.0 / 3, saturation: 0, brightness: 0) }
        #expect(editor.drawing.find(ids[0])?.style?.fill?.color?.hexString == "#ff0000")
        editor.commitColorAdjustment()
        #expect(editor.drawing.find(ids[0])?.style?.fill?.color?.hexString == "#00ff00")
    }

    @Test func clipboard() throws {
        let (editor, _) = three()
        let fragment = try #require(editor.copySelection())
        let other = makeEditor()
        other.paste(fragment.elements, images: fragment.images)
        #expect(other.elements.count == 3)
        #expect(other.selection.count == 3)
        other.paste(fragment.elements)
        #expect(other.elements.count == 6)
        #expect(other.bounds(other.elements[3].id).origin == Vec2(20, 20), "offset from the original")
    }

    @Test func imagesArePlacedToFit() throws {
        let editor = makeEditor()
        editor.placeImage(ImageAsset(data: Data([0]), pixelSize: Size2(800, 400), mimeType: "image/png"))
        #expect(editor.bounds(editor.elements[0].id) == Rect(x: 0, y: 100, width: 400, height: 200))
    }

    @Test func nothingSelectedDisablesMostCommands() {
        let editor = makeEditor()
        for command: Command in [.delete, .duplicate, .group, .ungroup, .makeMask, .align(.left), .combine(.union),
                                 .joinPaths, .outlineStroke, .placeTextOnPath, .selectNone, .selectAll, .desaturate] {
            #expect(!editor.canPerform(command), "\(command)")
            editor.perform(command)
        }
        #expect(!editor.canUndo)
    }
}

@MainActor @Suite struct PropertyTests {
    @Test func changesApplyToSelectionAndDefaults() {
        let editor = makeEditor()
        let id = editor.rectangle(10, 10, 50, 50)
        editor.apply(.strokeWidth(5))
        editor.apply(.opacity(0.5))
        editor.apply(.blendMode(.multiply))
        editor.apply(.shadowVisible(true))
        editor.apply(.shadowRadius(3))
        let element = editor.drawing.find(id)!
        #expect(element.style?.stroke?.width == 5)
        #expect(element.opacity == 0.5 && element.blendMode == .multiply)
        #expect(element.shadow?.radius == 3)
        #expect(editor.defaults.stroke.width == 5)
        #expect(editor.inspectedStyle.opacity == 0.5)

        editor.select([])
        let nextID = editor.rectangle(100, 100, 20, 20)
        let next = editor.drawing.find(nextID)!
        #expect(next.opacity == 0.5 && next.shadow?.radius == 3 && next.style?.stroke?.width == 5)
    }

    @Test func gradientsGetAPlacementFittedToTheObject() {
        let editor = makeEditor()
        let id = editor.rectangle(10, 20, 100, 40)
        editor.apply(.fill(.gradient(.default)))
        let transform = editor.drawing.find(id)?.style?.fillTransform
        #expect(transform?.start == Vec2(10, 40) && transform?.end == Vec2(110, 40))
        editor.tool = .select
        editor.drag(Vec2(110, 40), Vec2(60, 40))
        #expect(editor.drawing.find(id)?.style?.fillTransform?.transformedEnd == Vec2(60, 40))
    }

    @Test func paintReachesIntoGroupsButOpacityStaysOnTheGroup() {
        let editor = makeEditor()
        editor.rectangle(10, 10, 20, 20)
        editor.rectangle(40, 40, 20, 20)
        editor.select(Set(editor.elements.map(\.id)))
        editor.perform(.group)
        editor.apply(.fill(.color(.blue)))
        editor.apply(.opacity(0.25))
        let group = editor.elements[0]
        #expect(group.opacity == 0.25)
        #expect(group.children!.allSatisfy { $0.style?.fill == .color(.blue) && $0.opacity == 1 })
    }

    @Test func aSliderDragIsOneUndoStep() {
        let editor = makeEditor()
        let id = editor.rectangle(10, 10, 20, 20)
        editor.beginInteraction("Opacity")
        for value in stride(from: 0.9, to: 0.3, by: -0.1) { editor.apply(.opacity(value)) }
        editor.endInteraction()
        editor.undo()
        #expect(editor.drawing.find(id)?.opacity == 1)
    }
}

@MainActor @Suite struct LayerAndUndoTests {
    @Test func layerOperations() {
        let editor = makeEditor()
        editor.rectangle(10, 10, 20, 20)
        editor.addLayer()
        #expect(editor.drawing.layers.count == 2)
        #expect(editor.drawing.activeLayer.name == "Layer 2")
        editor.moveSelection(toLayer: editor.drawing.layers[1].id)
        #expect(editor.drawing.layers[1].elements.count == 1)
        editor.duplicateLayer(editor.drawing.layers[1].id)
        #expect(editor.drawing.layers.count == 3)
        #expect(Set(editor.elements.map(\.id)).count == 2)
        editor.moveLayer(from: 2, to: 0)
        #expect(editor.drawing.layers[0].name == "Layer 2 copy")
        editor.renameLayer(editor.drawing.layers[0].id, to: "  Ink  ")
        #expect(editor.drawing.layers[0].name == "Ink")
        editor.deleteLayer(editor.drawing.layers[0].id)
        editor.deleteLayer(editor.drawing.layers[0].id)
        #expect(!editor.canDeleteLayer)
        editor.deleteLayer(editor.drawing.layers[0].id)
        #expect(editor.drawing.layers.count == 1)
    }

    @Test func undoWalksAllTheWayBack() {
        let editor = makeEditor()
        let original = editor.drawing.layers
        editor.rectangle(10, 10, 20, 20)
        editor.rectangle(50, 50, 20, 20)
        editor.select(Set(editor.elements.map(\.id)))
        editor.perform(.group)
        editor.addLayer()
        let final = editor.drawing
        var steps = 0
        while editor.canUndo {
            editor.undo()
            steps += 1
        }
        #expect(steps == 4)
        #expect(editor.drawing.layers == original)
        while editor.canRedo { editor.redo() }
        #expect(editor.drawing == final)
    }

    @Test func changesReportTheAreaToRepaint() {
        let editor = makeEditor()
        let id = editor.rectangle(10, 10, 20, 20)
        editor.rectangle(300, 300, 20, 20)
        var changes: [ChangeSet] = []
        editor.onChange = { changes.append($0) }
        editor.select([id])
        #expect(changes.last?.documentChanged == false)
        editor.perform(.nudge(Vec2(10, 0)))
        let dirty = changes.last!.dirty!
        #expect(dirty.contains(Rect(x: 10, y: 10, width: 30, height: 20)))
        #expect(dirty.maxX < 50 && dirty.maxY < 50, "the far object is not repainted")
    }

    @Test func documentSettings() {
        let editor = makeEditor()
        editor.updateSettings { $0.showGrid = true; $0.gridSpacing = 0 }
        #expect(editor.drawing.settings.showGrid && editor.drawing.settings.gridSpacing == 1)
        editor.setSize(Size2(1, 100_000))
        #expect(editor.drawing.size == Size2(16, 16000))
    }

    /// Editing stays responsive with a large document.
    @Test func largeDocumentsStayQuick() {
        let editor = makeEditor { drawing in
            for i in 0..<10_000 {
                let rect = Rect(x: Double(i % 100) * 4, y: Double(i / 100) * 4, width: 3, height: 3)
                drawing.append(Element(content: .path(.rectangle(rect), Style(fill: .color(.red)))))
            }
        }
        editor.tool = .select
        editor.tap(Vec2(1.5, 1.5))  // fill the bounds cache
        let clock = ContinuousClock()
        let pick = clock.measure {
            for _ in 0..<20 { editor.tap(Vec2(1.5, 1.5)) }
        }
        #expect(pick < .seconds(3), "debug build budget; release is far quicker")
        #expect(editor.selection.count == 1)
    }
}
