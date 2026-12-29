import Foundation
import InkEditing
import InkGeometry
import InkModel
import Testing

/// Pictures have no anchors, so they are resized and turned by their frame.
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
        // The knob stands 32 points above the top edge.
        editor.drag(Vec2(300, 118), Vec2(382, 200))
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
                if case .textHandle(let point, _) = $0 { point } else { nil }
            }
        }
        editor.drag(Vec2(400, 250), Vec2(500, 300))
        #expect(handles.count == 4)
        for (handle, corner) in zip(handles, corners(editor)) {
            #expect(handle.distance(to: corner) < 0.001)
        }
    }
}
