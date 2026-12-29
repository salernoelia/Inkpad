import InkEditing
import InkGeometry
import InkModel
import Testing

/// A second finger cancels whatever the first one started, so that two-finger
/// taps and pinches never leave a trace.
@MainActor @Suite struct CancelTests {
    private func touchThenCancel(_ editor: Editor, at point: Vec2) {
        editor.pointer(.began, PointerEvent(point, device: .touch))
        editor.pointer(.cancelled, PointerEvent(point, device: .touch))
    }

    @Test(arguments: [ToolKind.select, .pen, .addAnchor, .scissors, .freehand, .eraser, .rectangle, .text,
                      .eyedropper, .scale, .rotate])
    func cancelledTouchLeavesNoTrace(tool: ToolKind) {
        let editor = makeEditor()
        let id = editor.rectangle(10, 10, 100, 100)
        editor.select([id])
        editor.tool = tool
        let drawing = editor.drawing
        let selection = editor.selection
        let defaults = editor.defaults.fill
        // On an edge, on an anchor and in empty space.
        for point in [Vec2(60, 10), Vec2(10, 10), Vec2(400, 400)] {
            touchThenCancel(editor, at: point)
            #expect(editor.drawing == drawing)
            #expect(editor.selection == selection)
            #expect(editor.defaults.fill == defaults)
        }
    }

    @Test func cancellingThePenKeepsThePointsAlreadyPlaced() throws {
        let editor = makeEditor()
        editor.tool = .pen
        for point in [Vec2(10, 10), Vec2(100, 10)] {
            editor.pointer(.began, PointerEvent(point))
            editor.pointer(.ended, PointerEvent(point))
        }
        touchThenCancel(editor, at: Vec2(100, 200))
        #expect(editor.elements.first?.contours.first?.nodes.count == 2)
        editor.pointer(.began, PointerEvent(Vec2(100, 100)))
        editor.pointer(.ended, PointerEvent(Vec2(100, 100)))
        #expect(editor.elements.count == 1)
        #expect(editor.elements.first?.contours.first?.nodes.count == 3)
    }

    @Test func outlineViewIsNotAnUndoStep() {
        let editor = makeEditor()
        _ = editor.rectangle(10, 10, 20, 20)
        editor.updateSettings { $0.outlineMode = true }
        editor.undo()
        #expect(editor.elements.isEmpty)
        #expect(editor.drawing.settings.outlineMode)
    }
}

@MainActor @Suite struct PageSetupTests {
    @Test func theChosenPageIsNotAnUndoStep() {
        let editor = makeEditor()
        editor.setUpPage(size: Size2(595, 842), units: .millimeters)
        #expect(editor.drawing.size == Size2(595, 842))
        #expect(editor.drawing.settings.units == .millimeters)
        #expect(!editor.canUndo)
    }
}
