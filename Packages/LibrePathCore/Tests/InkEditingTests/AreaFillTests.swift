import InkEditing
import InkGeometry
import InkModel
import Testing

@MainActor @Suite struct AreaFillTests {
    /// Two lines across and two down, crossing in a square from 100 to 200.
    private func hash(_ editor: Editor) {
        editor.tool = .line
        editor.drag(Vec2(50, 100), Vec2(250, 100))
        editor.drag(Vec2(50, 200), Vec2(250, 200))
        editor.drag(Vec2(100, 50), Vec2(100, 250))
        editor.drag(Vec2(200, 50), Vec2(200, 250))
        editor.tool = .areaFill
    }

    @Test func tapColoursTheAreaUnderTheLines() throws {
        let editor = makeEditor()
        hash(editor)
        editor.tap(Vec2(150, 150))
        #expect(editor.elements.count == 5)
        // Lowest, so that all four lines are drawn over it.
        let area = try #require(editor.elements.first)
        #expect(editor.bounds(area.id) == Rect(x: 100, y: 100, width: 100, height: 100))
        #expect(area.style?.fill == .color(editor.areaColor))
        #expect(area.style?.stroke == nil)
        #expect(area.style?.fill != .color(.white))
        #expect(editor.selection.isEmpty)
        editor.undo()
        #expect(editor.elements.count == 4)
    }

    @Test func tappingAgainRecolours() throws {
        let editor = makeEditor()
        hash(editor)
        editor.tap(Vec2(150, 150))
        let red = InkColor(red: 1, green: 0, blue: 0)
        editor.defaults.fill = .color(red)
        editor.tap(Vec2(120, 180))
        #expect(editor.elements.count == 5)
        #expect(editor.elements[0].style?.fill == .color(red))
    }

    @Test func draggingFillsEveryAreaPassedAsOneStep() {
        let editor = makeEditor()
        hash(editor)
        editor.tool = .line
        editor.drag(Vec2(150, 50), Vec2(150, 250))
        editor.tool = .areaFill
        editor.drag(Vec2(120, 150), Vec2(180, 150))
        #expect(editor.elements.count == 7)
        editor.undo()
        #expect(editor.elements.count == 5)
    }

    @Test func nothingClosedSaysSo() {
        let editor = makeEditor()
        hash(editor)
        var requests: [EditorRequest] = []
        editor.onRequest = { requests.append($0) }
        editor.tap(Vec2(60, 60))
        #expect(requests == [.explainNoArea])
        #expect(editor.elements.count == 4)
    }

    @Test func colourGoesBetweenAShapesFillAndItsLine() throws {
        let editor = makeEditor()
        editor.rectangle(100, 100, 100, 100)
        editor.tool = .line
        editor.drag(Vec2(150, 80), Vec2(150, 220))
        editor.tool = .areaFill
        editor.tap(Vec2(120, 150))
        // The rectangle's white, the new half, its outline, then the line.
        let elements = editor.elements
        #expect(elements.count == 4)
        #expect(elements[0].style?.fill == .color(.white) && elements[0].style?.stroke == nil)
        #expect(editor.bounds(elements[1].id) == Rect(x: 100, y: 100, width: 50, height: 100))
        #expect(elements[2].style?.fill == nil && elements[2].style?.stroke != nil)
    }

    @Test func whiteFilledOpenLinesStopHidingWhatIsUnderThem() {
        let editor = makeEditor()
        editor.tool = .spiral
        editor.drag(Vec2(200, 200), Vec2(380, 200))
        editor.drag(Vec2(240, 220), Vec2(60, 220))
        #expect(editor.elements.allSatisfy { $0.style?.fill == .color(.white) })
        editor.tool = .areaFill
        for x in stride(from: 60.0, through: 340, by: 40) {
            editor.tap(Vec2(x, 203))
        }
        #expect(editor.elements.filter { $0.style?.stroke != nil }.allSatisfy { $0.style?.fill == nil })
    }

    @Test func theStandInColourIsGivenBack() {
        let editor = makeEditor()
        #expect(editor.defaults.fill == .color(.white))
        editor.tool = .areaFill
        #expect(editor.defaults.fill != .color(.white))
        editor.tool = .rectangle
        #expect(editor.defaults.fill == .color(.white))

        editor.tool = .areaFill
        let red = Fill.color(InkColor(red: 1, green: 0, blue: 0))
        editor.defaults.fill = red
        editor.tool = .select
        #expect(editor.defaults.fill == red)
    }

    @Test func crossingSpiralsFillCellByCell() {
        let editor = makeEditor()
        editor.defaults.fill = nil
        editor.tool = .spiral
        editor.drag(Vec2(200, 200), Vec2(380, 200))
        // Off centre, so that the two cut across each other.
        editor.drag(Vec2(240, 220), Vec2(60, 220))
        editor.tool = .areaFill
        for x in stride(from: 60.0, through: 340, by: 40) {
            editor.tap(Vec2(x, 203))
        }
        let filled = editor.elements.filter { $0.style?.stroke == nil }
        #expect(filled.count >= 2)
        #expect(editor.elements.count == 2 + filled.count)
    }
}
