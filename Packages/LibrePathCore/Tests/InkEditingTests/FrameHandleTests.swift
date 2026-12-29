import Foundation
import InkEditing
import InkGeometry
import InkModel
import Testing

/// Whole objects are resized and turned by the box around them.
@MainActor @Suite struct FrameHandleTests {
    /// A 200 × 100 picture centred on (300, 200).
    private func picture() -> Editor {
        let editor = makeEditor()
        editor.placeImage(ImageAsset(data: Data([0]), pixelSize: Size2(200, 100), mimeType: "image/png"),
                          at: Vec2(300, 200))
        editor.tool = .select
        return editor
    }

    private func corners(_ editor: Editor) -> [Vec2] {
        guard case .image(let id, let transform) = editor.drawing.allElements[0].content,
              let asset = editor.drawing.images[id] else { return [] }
        return asset.naturalBounds.corners.map(transform.apply)
    }

    @Test func draggingACornerResizesAboutTheOppositeOne() {
        let editor = picture()
        editor.drag(Vec2(400, 250), Vec2(500, 300))
        let result = corners(editor)
        #expect(result[0].distance(to: Vec2(200, 150)) < 0.001)
        #expect(result[2].distance(to: Vec2(500, 300)) < 0.001)
        editor.undo()
        #expect(corners(editor)[2].distance(to: Vec2(400, 250)) < 0.001)
    }

    @Test func draggingTheKnobTurnsAboutTheCentre() {
        let editor = picture()
        // The knob stands 32 points below the bottom edge.
        editor.drag(Vec2(300, 282), Vec2(218, 200))
        let result = corners(editor)
        #expect(result[0].distance(to: Vec2(350, 100)) < 0.001)
        #expect(result[2].distance(to: Vec2(250, 300)) < 0.001)
    }

    @Test func draggingTheMiddleStillMoves() {
        let editor = picture()
        editor.drag(Vec2(300, 200), Vec2(320, 230))
        #expect(corners(editor)[0].distance(to: Vec2(220, 180)) < 0.001)
    }

    /// The view redraws its chrome from the change that ends a drag.
    @Test func handlesDrawnOnReleaseSitOnTheNewCorners() {
        let editor = picture()
        var handles: [Vec2] = []
        editor.onChange = { [unowned editor] _ in
            handles = editor.overlay().compactMap {
                if case .grip(let point) = $0 { point } else { nil }
            }
        }
        editor.drag(Vec2(400, 250), Vec2(500, 300))
        // Four corners, then four sides.
        #expect(handles.count == 8)
        for (handle, corner) in zip(handles, corners(editor)) {
            #expect(handle.distance(to: corner) < 0.001)
        }
    }

    @Test func draggingASideStretchesOneWay() {
        let editor = picture()
        editor.drag(Vec2(400, 200), Vec2(500, 230))
        let result = corners(editor)
        #expect(result[0].distance(to: Vec2(200, 150)) < 0.001)
        #expect(result[2].distance(to: Vec2(500, 250)) < 0.001)
    }

    @Test func theBoxSitsOnAShapeAndPointsBelongToTheOtherPointer() {
        let editor = makeEditor()
        let id = editor.rectangle(100, 100, 100, 100)
        editor.select([id])
        // With no anchors shown, the grip is on the corner itself.
        editor.drag(Vec2(200, 200), Vec2(300, 300))
        #expect(editor.bounds(id) == Rect(x: 100, y: 100, width: 200, height: 200))
        editor.tool = .directSelect
        #expect(!editor.overlay().contains { if case .grip = $0 { true } else { false } })
        editor.drag(Vec2(300, 300), Vec2(340, 320))
        #expect(editor.drawing.find(id)?.path?.nodes[2].anchor == Vec2(340, 320))
        #expect(editor.drawing.find(id)?.path?.nodes[0].anchor == Vec2(100, 100))
    }

    @Test func oneBoxGoesAroundSeveralShapes() {
        let editor = makeEditor()
        let a = editor.rectangle(100, 100, 50, 50)
        let b = editor.rectangle(250, 100, 50, 50)
        editor.select([a, b])
        editor.drag(Vec2(300, 150), Vec2(500, 200))
        #expect(editor.bounds(a) == Rect(x: 100, y: 100, width: 100, height: 100))
        #expect(editor.bounds(b) == Rect(x: 400, y: 100, width: 100, height: 100))
    }

    @Test(arguments: [ToolKind.scale, .rotate])
    func theBoxWorksWithTheTransformToolsToo(tool: ToolKind) {
        let editor = makeEditor()
        let id = editor.rectangle(100, 100, 100, 100)
        editor.select([id])
        editor.tool = tool
        editor.drag(Vec2(216, 216), Vec2(316, 316))
        #expect(editor.bounds(id) == Rect(x: 100, y: 100, width: 200, height: 200))
    }
}
