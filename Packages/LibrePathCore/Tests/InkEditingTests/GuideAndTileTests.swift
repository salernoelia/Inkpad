import InkEditing
import InkGeometry
import InkModel
import Testing

@MainActor @Suite struct RulerGuideTests {
    private func placed(_ axis: RulerGuide.Axis, _ at: Vec2, in editor: Editor) {
        editor.beginGuide(axis, at: .zero)
        editor.moveGuide(to: at)
        editor.dropGuide()
    }

    @Test func aGuideIsPlacedMovedAndRemovedAsUndoSteps() {
        let editor = makeEditor()
        placed(.vertical, Vec2(120, 40), in: editor)
        #expect(editor.rulerGuides == [RulerGuide(.vertical, at: 120)])
        editor.drag(Vec2(120, 300), Vec2(150, 300))
        #expect(editor.rulerGuides == [RulerGuide(.vertical, at: 150)])
        editor.undo()
        #expect(editor.rulerGuides == [RulerGuide(.vertical, at: 120)])
        editor.discardsGuide = { _, point in point.x < 0 }
        editor.drag(Vec2(120, 300), Vec2(-20, 300))
        #expect(editor.rulerGuides.isEmpty)
        editor.undo()
        editor.undo()
        #expect(editor.rulerGuides.isEmpty)
    }

    @Test func droppingANewGuideOnItsRulerLeavesNothingToUndo() {
        let editor = makeEditor()
        editor.discardsGuide = { _, _ in true }
        placed(.horizontal, Vec2(10, 10), in: editor)
        #expect(editor.rulerGuides.isEmpty && !editor.canUndo)
    }

    @Test func movedAndDrawnObjectsStickToGuides() {
        let editor = makeEditor()
        let id = editor.rectangle(20, 20, 50, 50)
        placed(.vertical, Vec2(200, 40), in: editor)
        editor.tool = .select
        editor.drag(Vec2(45, 45), Vec2(45 + 126, 145))
        // The right side was 4 off the line.
        #expect(abs(editor.bounds(id).maxX - 200) < 0.001 || abs(editor.bounds(id).midX - 200) < 0.001)
        #expect(abs(editor.bounds(id).minY - 120) < 0.001)
        let drawn = editor.rectangle(195, 300, 60, 60)
        #expect(abs(editor.bounds(drawn).minX - 200) < 0.001)
        editor.updateSettings { $0.showsGuides = false }
        let free = editor.rectangle(195, 220, 30, 30)
        #expect(abs(editor.bounds(free).minX - 195) < 0.001)
    }

    @Test func anObjectOverAGuideIsTakenFirst() {
        let editor = makeEditor()
        let id = editor.rectangle(100, 100, 80, 80)
        placed(.vertical, Vec2(130, 40), in: editor)
        editor.tool = .select
        editor.drag(Vec2(130, 140), Vec2(130, 200))
        #expect(editor.rulerGuides == [RulerGuide(.vertical, at: 130)])
        #expect(abs(editor.bounds(id).minY - 160) < 0.001)
    }
}

@MainActor @Suite struct PatternLibraryTests {
    private let dots = PatternID("preset.dots")

    /// A square filled with `pattern`, selected.
    private func filled(_ editor: Editor, _ pattern: PatternID) -> ElementID {
        editor.defaults.fill = .pattern(PatternFill(pattern: pattern))
        let id = editor.rectangle(100, 100, 200, 200)
        editor.tool = .select
        editor.select([id])
        return id
    }

    @Test func aCopyIsTakenByTheSelectionAndChangesAlone() throws {
        let editor = makeEditor()
        let other = filled(editor, dots)
        let id = filled(editor, dots)
        let copy = try #require(editor.duplicatePattern(dots))
        #expect(editor.drawing.find(id)?.style?.fill?.pattern?.pattern == copy)
        #expect(editor.drawing.find(other)?.style?.fill?.pattern?.pattern == dots)
        let tile = try #require(editor.drawing.patterns[copy])
        let red = InkColor(red: 1, green: 0, blue: 0)
        editor.setPattern(copy, to: tile.replacing(tile.colors[0], with: red), name: "Change Color")
        #expect(editor.drawing.patterns[copy]?.colors == [red])
        #expect((editor.drawing.patterns[dots] ?? PatternTile.preset(dots))?.colors == PatternTile.preset(dots)?.colors)
        editor.undo()
        editor.undo()
        #expect(editor.drawing.patterns[copy] == nil)
        #expect(editor.drawing.find(id)?.style?.fill?.pattern?.pattern == dots)
        #expect(editor.duplicatePattern(dots) != editor.duplicatePattern(dots))
        #expect(Set(editor.drawing.patterns.values.map(\.name)).count == editor.drawing.patterns.count)
    }

    @Test func editingShowsOnlyTheTile() {
        let editor = makeEditor()
        let id = filled(editor, dots)
        editor.editPattern(dots)
        #expect(editor.canvasBounds == Rect(x: 0, y: 0, width: 20, height: 20))
        #expect(editor.drawing.workingLayers.flatMap(\.elements).count == 1)
        #expect(editor.drawing.finished.layers.count == 1)
        // Nothing of the drawing can be reached meanwhile.
        editor.tap(Vec2(200, 200))
        #expect(editor.selection.isEmpty)
        editor.finishTileEdit()
        #expect(editor.canvasBounds == editor.drawing.bounds)
        #expect(editor.selection.elements == [id])
        #expect(!editor.drawing.layers.contains { $0.editsPattern != nil })
    }

    @Test func onlyLookingLeavesTheTileAsItWas() {
        let editor = makeEditor()
        _ = filled(editor, dots)
        let before = editor.drawing.patterns
        editor.editPattern(dots)
        editor.finishTileEdit()
        #expect(editor.drawing.patterns == before)
        editor.editPattern(PatternID("preset.grid"))
        editor.finishTileEdit()
        #expect(editor.drawing.patterns == before)
    }

    @Test func undoWorksWhileEditingAndAfterwards() {
        let editor = makeEditor()
        _ = filled(editor, dots)
        editor.editPattern(dots)
        let drawn = editor.rectangle(1, 1, 4, 4)
        #expect(editor.drawing.patterns[dots]?.elements.count == 2)
        // In the tile's own colour, as it cannot be filled with itself.
        #expect(editor.drawing.find(drawn)?.style?.fill?.color == PatternTile.preset(dots)?.colors.first)
        editor.undo()
        #expect(editor.tileEdit != nil)
        editor.redo()
        editor.finishTileEdit()
        #expect(editor.defaults.fill?.pattern?.pattern == dots)
        #expect(editor.drawing.patterns[dots]?.elements.count == 2)
        editor.undo()
        #expect(editor.tileEdit == nil && editor.drawing.layers.count == 1)
        #expect((editor.drawing.patterns[dots] ?? PatternTile.preset(dots))?.elements.count == 1)
    }
}
