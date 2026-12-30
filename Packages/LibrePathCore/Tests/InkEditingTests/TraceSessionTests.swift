import Foundation
import InkGeometry
import InkModel
import InkTrace
import Testing
@testable import InkEditing

@MainActor @Suite struct TraceSessionTests {
    /// Two squares, in an image half the size of the one placed.
    private let result = TraceResult(layers: [
        .init(color: TraceColor(red: 1, green: 0, blue: 0), contours: [.rectangle(Rect(x: 0, y: 0, width: 100, height: 50))]),
        .init(color: TraceColor(red: 0, green: 0, blue: 1), contours: [.rectangle(Rect(x: 0, y: 0, width: 50, height: 50))]),
    ], size: Size2(100, 50))

    private func tracing() -> (Editor, ElementID) {
        let editor = makeEditor()
        editor.placeImage(ImageAsset(data: Data([0]), pixelSize: Size2(200, 100), mimeType: "image/png"), at: Vec2(300, 200))
        let id = editor.selection.elements.first!
        editor.perform(.traceImage)
        return (editor, id)
    }

    @Test func onlyASingleImageCanBeTraced() {
        let editor = makeEditor()
        #expect(!editor.canPerform(.traceImage))
        editor.placeImage(ImageAsset(data: Data([0]), pixelSize: Size2(200, 100), mimeType: "image/png"), at: Vec2(300, 200))
        #expect(editor.canPerform(.traceImage))
    }

    @Test func shapesLieWhereTheImageIs() throws {
        let (editor, id) = tracing()
        let bounds = try #require(editor.geometry.bounds(of: editor.drawing.find(id)!))
        let before = editor.drawing
        #expect(editor.traceSession?.isBusy == true)
        editor.showTrace(result, for: TraceOptions())
        #expect(editor.traceSession?.isBusy == false)
        #expect(editor.drawing == before)
        #expect(!editor.preview.isEmpty)
        editor.finishTraceSession()
        #expect(editor.elements.count == 1)
        let group = try #require(editor.elements.first)
        #expect(group.children?.count == 2)
        let traced = try #require(editor.geometry.bounds(of: group))
        #expect(abs(traced.width - bounds.width) < 1e-6 && abs(traced.minX - bounds.minX) < 1e-6)
        #expect(editor.selection.elements == [group.id])
        editor.undo()
        #expect(editor.drawing.layers == before.layers)
    }

    @Test func theImageCanStay() {
        let (editor, id) = tracing()
        editor.showTrace(result, for: TraceOptions())
        editor.setTrace(keepsImage: true)
        #expect(editor.preview.replacements[id]?.children?.count == 2)
        editor.finishTraceSession()
        #expect(editor.elements.count == 2)
        #expect(editor.elements.first?.id == id)
    }

    @Test func thePointsOfTheShapesCanBeShown() {
        let (editor, _) = tracing()
        var points: [Vec2] {
            editor.overlay().compactMap { primitive -> [Vec2]? in
                guard case .points(let points, _) = primitive else { return nil }
                return points
            }.flatMap(\.self)
        }
        #expect(points.isEmpty)
        editor.showTrace(result, for: TraceOptions())
        #expect(points.count == 8)
        editor.setTrace(showsPoints: false)
        #expect(points.isEmpty)
        editor.setTrace(showsPoints: true)
        editor.setTrace(compares: true)
        #expect(points.isEmpty)
        editor.setTrace(compares: false)
        editor.finishTraceSession(apply: false)
        #expect(points.isEmpty)
    }

    @Test func holdingToCompareShowsTheImage() {
        let (editor, _) = tracing()
        editor.showTrace(result, for: TraceOptions())
        editor.setTrace(compares: true)
        #expect(editor.preview.isEmpty)
        editor.setTrace(compares: false)
        #expect(!editor.preview.isEmpty)
    }

    @Test func undoAndCancelLeaveTheImage() {
        for cancel in [true, false] {
            let (editor, id) = tracing()
            editor.showTrace(result, for: TraceOptions())
            if cancel { editor.finishTraceSession(apply: false) } else { editor.undo() }
            #expect(editor.traceSession == nil)
            #expect(editor.elements.map(\.id) == [id])
            #expect(editor.preview.isEmpty)
        }
    }

    @Test func endingBeforeThereAreShapesChangesNothing() {
        let (editor, id) = tracing()
        editor.finishTraceSession()
        #expect(editor.elements.map(\.id) == [id])
        editor.showTrace(result, for: TraceOptions())
        #expect(editor.preview.isEmpty)
    }

    @Test func aTapBesideTheBarKeepsTheShapes() {
        let (editor, _) = tracing()
        editor.showTrace(result, for: TraceOptions())
        editor.tap(Vec2(5, 5))
        #expect(editor.traceSession == nil)
        #expect(editor.elements.first?.children?.count == 2)
    }

    @Test func anImageInAGroupIsReplacedThere() throws {
        let (editor, _) = tracing()
        editor.finishTraceSession(apply: false)
        editor.drawing.append(Element(content: .path(.rectangle(Rect(x: 0, y: 0, width: 9, height: 9)), Style(fill: .color(.black)))))
        editor.perform(.selectAll)
        editor.perform(.group)
        let image = try #require(editor.elements.first?.children?.first?.id)
        editor.select([image])
        editor.perform(.traceImage)
        guard editor.traceSession != nil else { return }
        editor.showTrace(result, for: TraceOptions())
        editor.finishTraceSession()
        #expect(editor.elements.count == 1)
        #expect(editor.elements.first?.children?.first?.children?.count == 2)
    }
}
