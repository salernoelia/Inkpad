import CoreGraphics
import Foundation
import InkCoreGraphics
import InkEditing
import InkGeometry
import InkModel
import InkTrace
import QuartzCore
import Testing
@testable import InkCanvas

@Suite struct ViewportTests {
    @Test func conversionsInvert() {
        let viewport = Viewport(scale: 2.5, offset: Vec2(30, -10), size: Size2(800, 600))
        let p = Vec2(12, 34)
        #expect(viewport.toDocument(viewport.toView(p)).distance(to: p) < 1e-9)
    }

    @Test func zoomKeepsTheAnchorFixed() {
        var viewport = Viewport(scale: 1, offset: Vec2(10, 10), size: Size2(800, 600))
        let anchor = Vec2(200, 300)
        let before = viewport.toDocument(anchor)
        viewport.zoom(by: 3, around: anchor)
        #expect(viewport.scale == 3)
        #expect(viewport.toDocument(anchor).distance(to: before) < 1e-9)
        viewport.zoom(by: 1000, around: anchor)
        #expect(viewport.scale == Viewport.maximumScale)
        viewport.zoom(by: -1, around: anchor)
        #expect(viewport.scale == Viewport.maximumScale)
    }

    @Test func zoomKeepsTheAnchorFixedOnATurnedCanvas() {
        var viewport = Viewport(scale: 1, offset: Vec2(10, 10), size: Size2(800, 600))
        viewport.rotate(to: 0.7, around: Vec2(400, 300))
        let anchor = Vec2(200, 300)
        let before = viewport.toDocument(anchor)
        viewport.zoom(by: 1.01, around: anchor)
        #expect(viewport.toView(before).distance(to: anchor) < 1e-9)
    }

    /// Pinching, turning and moving at once, as the gestures report it.
    @Test func theDrawingStaysUnderBothFingers() {
        var viewport = Viewport(scale: 1.5, offset: Vec2(30, -20), size: Size2(800, 600))
        func fingers(_ t: Double) -> (Vec2, Vec2) {
            let middle = Vec2(400 + 60 * t, 300 - 40 * t)
            let reach = Vec2(cos(1.2 * t), sin(1.2 * t)) * (100 + 80 * t)
            return (middle - reach, middle + reach)
        }
        let start = fingers(0)
        let held = (viewport.toDocument(start.0), viewport.toDocument(start.1))
        var last = start
        for step in 1...60 {
            let t = Double(step) / 60
            let now = fingers(t)
            let middle = (now.0 + now.1) / 2
            viewport.offset += middle - (last.0 + last.1) / 2
            viewport.zoom(by: now.0.distance(to: now.1) / last.0.distance(to: last.1), around: middle)
            viewport.rotate(to: 1.2 * t, around: middle)
            #expect(viewport.toView(held.0).distance(to: now.0) < 1e-6)
            #expect(viewport.toView(held.1).distance(to: now.1) < 1e-6)
            last = now
        }
    }

    @Test func fitCentresTheContent() {
        var viewport = Viewport(size: Size2(1000, 500))
        viewport.fit(Rect(x: 0, y: 0, width: 400, height: 400), margin: 50)
        #expect(viewport.scale == 1)
        #expect(viewport.toView(Vec2(200, 200)) == Vec2(500, 250))
    }

    @Test func fitKeepsClearOfWhatFloatsAlongTheEdges() {
        var viewport = Viewport(size: Size2(1000, 500))
        viewport.fit(Rect(x: 0, y: 0, width: 400, height: 400), margin: 25,
                     insets: ViewInsets(top: 50, leading: 100, trailing: 300))
        #expect(viewport.scale == 1)
        #expect(viewport.toView(Vec2(200, 200)) == Vec2(400, 275))
    }

    @Test func panningCannotLoseThePage() {
        var viewport = Viewport(size: Size2(800, 600))
        viewport.offset = Vec2(5000, -5000)
        viewport.constrain(to: Rect(x: 0, y: 0, width: 100, height: 100))
        #expect(viewport.toView(Vec2(0, 0)).x == 740)
        #expect(viewport.toView(Vec2(100, 100)).y == 60)
    }
}

/// Reads what the canvas holds for a document point: the lifted drag picture if
/// it covers the point, otherwise the tile, otherwise the white page. Each
/// bitmap's first row belongs at the top of its layer, as in a flipped view.
@MainActor private func color(_ controller: CanvasController, atDocument point: Vec2) -> (r: Int, g: Int, b: Int) {
    func sample(_ layer: CALayer, frame: CGRect) -> (r: Int, g: Int, b: Int, a: Int)? {
        guard frame.contains(point.cgPoint), let contents = layer.contents else { return nil }
        let image = contents as! CGImage
        var pixel = [UInt8](repeating: 0, count: 4)
        let x = (point.x - frame.minX) / frame.width * Double(image.width)
        let y = (point.y - frame.minY) / frame.height * Double(image.height)
        pixel.withUnsafeMutableBytes { buffer in
            let ctx = CGContext(data: buffer.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                space: DisplayListRenderer.colorSpace,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            // Shift the wanted pixel to the single one the context holds.
            ctx.draw(image, in: CGRect(x: -x.rounded(.down), y: -(Double(image.height) - y.rounded(.down) - 1),
                                       width: Double(image.width), height: Double(image.height)))
        }
        return (Int(pixel[0]), Int(pixel[1]), Int(pixel[2]), Int(pixel[3]))
    }

    let lift = controller.lift
    if lift.contents != nil,
       let hit = sample(lift, frame: CGRect(origin: lift.position, size: lift.bounds.size)), hit.a > 128 {
        return (hit.r, hit.g, hit.b)
    }
    for tile in controller.tiles.root.sublayers?.last?.sublayers ?? [] {
        if let hit = sample(tile, frame: tile.frame), hit.a > 128 { return (hit.r, hit.g, hit.b) }
    }
    return (255, 255, 255)
}

@MainActor @Suite struct CanvasControllerTests {
    @Test func returnAndEscapeCloseAPattern() {
        let editor = Editor(drawing: Drawing(size: Size2(400, 400)))
        let controller = CanvasController(editor: editor)
        controller.setViewSize(Size2(800, 600))
        let before = controller.viewport
        for key in [CanvasKey.enter, .escape] {
            editor.editPattern(PatternID("preset.dots"))
            #expect(controller.viewport != before)
            controller.handle(key)
            #expect(editor.tileEdit == nil && controller.viewport == before)
        }
        // Escape first lets go of what is selected.
        editor.editPattern(PatternID("preset.dots"))
        editor.perform(.selectAll)
        controller.handle(.escape)
        #expect(editor.tileEdit != nil && editor.selection.isEmpty)
    }

    /// Windows pass through small sizes while they are first laid out.
    @Test func turningKeepsThePointUnderTheFingers() {
        var viewport = Viewport(scale: 2, offset: Vec2(40, 10), size: Size2(800, 600))
        let anchor = Vec2(300, 200)
        let held = viewport.toDocument(anchor)
        viewport.rotate(to: .pi / 2, around: anchor)
        #expect(viewport.toView(held).distance(to: anchor) < 1e-9)
        // A step to the right in the document now goes down the screen.
        #expect(viewport.toView(held + Vec2(10, 0)).distance(to: anchor + Vec2(0, 20)) < 1e-9)
        #expect(viewport.toDocument(viewport.toView(Vec2(7, -3))).distance(to: Vec2(7, -3)) < 1e-9)
        let applied = Vec2(7, -3).cgPoint.applying(viewport.transform)
        #expect(Vec2(applied).distance(to: viewport.toView(Vec2(7, -3))) < 1e-9)
        // Tiles are picked from the upright box around what is in view.
        #expect(abs(viewport.visibleDocumentRect.width - 300) < 1e-9)
        #expect(abs(viewport.visibleDocumentRect.height - 400) < 1e-9)

        viewport.fit(Rect(x: 0, y: 0, width: 100, height: 100))
        #expect(viewport.rotation == 0)
    }

    @Test func aTurnFollowsTheFingersOnceItHasBegun() {
        var twist = Twist()
        #expect(twist.turn(to: 0.1, spread: 300) == nil)
        let first = twist.turn(to: 0.3, spread: 300)!
        #expect(abs(first - (0.3 - Twist.slack)) < 1e-9)
        let next = twist.turn(to: 0.5, spread: 300)!
        #expect(abs(next - first - 0.2) < 1e-9)
    }

    @Test func fingersPinchedTogetherDoNotSpinTheCanvas() {
        var twist = Twist()
        #expect(twist.turn(to: 2, spread: 40) == nil)
        // Spreading again carries on from where the fingers are now.
        let turned = twist.turn(to: 2.3, spread: 300)!
        #expect(abs(turned - (0.3 - Twist.slack)) < 1e-9)
    }

    @Test func nearlySquareAnglesSnap() {
        #expect(Viewport.snapped(0.04) == 0)
        #expect(Viewport.snapped(.pi / 2 - 0.05) == .pi / 2)
        #expect(Viewport.snapped(0.3) == 0.3)
    }

    @Test func thePageStaysFittedUntilTheUserZooms() {
        let controller = CanvasController(editor: Editor(drawing: Drawing(size: Size2(1000, 500))))
        controller.setViewSize(Size2(100, 100))
        controller.setViewSize(Size2(1080, 800))
        #expect(abs(controller.viewport.scale - 1) < 1e-9)

        controller.zoom(by: 2)
        controller.setViewSize(Size2(600, 600))
        #expect(abs(controller.viewport.scale - 2) < 1e-9)

        controller.zoomToFit()
        controller.setViewSize(Size2(1080, 800))
        #expect(abs(controller.viewport.scale - 1) < 1e-9)
    }

    private func setUp() -> CanvasController {
        var drawing = Drawing(size: Size2(400, 400))
        drawing.append(Element(content: .path(.rectangle(Rect(x: 50, y: 50, width: 100, height: 60)),
                                              Style(fill: .color(.red)))))
        let editor = Editor(drawing: drawing, textEngine: CachingTextLayoutEngine(CoreTextLayoutEngine()),
                            booleanEngine: CGPathBooleanEngine())
        let controller = CanvasController(editor: editor)
        controller.rootLayer.frame = CGRect(x: 0, y: 0, width: 600, height: 600)
        controller.displayScale = 2
        controller.setViewSize(Size2(600, 600))
        controller.renderImmediately()
        return controller
    }

    @Test func fitsThePageOnFirstLayout() {
        let controller = setUp()
        #expect(controller.viewport.scale == 520.0 / 400)
        #expect(controller.viewport.toView(Vec2(200, 200)) == Vec2(300, 300))
        #expect(controller.editor.viewScale == controller.viewport.scale)
        #expect(controller.tiles.tileCount > 0 && controller.tiles.isUpToDate)
    }

    @Test func whatLiesFarFromThePageIsDrawnToo() {
        var drawing = Drawing(size: Size2(100, 100))
        // More than a page's length beyond the page, where a margin of tiles ends.
        drawing.append(Element(content: .path(.rectangle(Rect(x: 300, y: 20, width: 900, height: 60)),
                                              Style(fill: .color(.red)))))
        let controller = CanvasController(editor: Editor(drawing: drawing))
        controller.rootLayer.frame = CGRect(x: 0, y: 0, width: 1400, height: 300)
        controller.displayScale = 2
        controller.setViewSize(Size2(1400, 300))
        controller.zoomToActualSize()
        controller.pan(by: Vec2(40, 100) - controller.viewport.toView(.zero))
        controller.renderImmediately()
        for x in [320.0, 700, 1000, 1180] {
            let color = color(controller, atDocument: Vec2(x, 50))
            #expect(color.r > 200 && color.g < 60, "at \(x)")
        }
    }

    @Test func tilesShowTheDrawingTheRightWayUp() {
        let controller = setUp()
        let inside = color(controller, atDocument: Vec2(100, 60))
        #expect(inside.r > 200 && inside.g < 60)
        // The mirror position must stay white, or the image is upside down.
        let mirrored = color(controller, atDocument: Vec2(100, 340))
        #expect(mirrored.r > 240 && mirrored.g > 240 && mirrored.b > 240)
    }

    @Test func editsAreRepainted() {
        let controller = setUp()
        let id = controller.editor.drawing.allElements[0].id
        controller.editor.select([id])
        controller.editor.apply(.fill(.color(.blue)))
        let pixel = color(controller, atDocument: Vec2(100, 80))
        #expect(pixel.b > 200 && pixel.r < 60)
        controller.editor.perform(.delete)
        let empty = color(controller, atDocument: Vec2(100, 80))
        #expect(empty.r > 240 && empty.g > 240)
    }

    @Test func draggingLiftsTheObjectAndPutsItDown() {
        let controller = setUp()
        func view(_ x: Double, _ y: Double) -> Vec2 { controller.viewport.toView(Vec2(x, y)) }
        controller.pointer(.began, at: view(100, 80))
        controller.pointer(.moved, at: view(100, 180))
        controller.pointer(.moved, at: view(100, 280))
        // Gone from its old place, visible at the new one, model unchanged.
        #expect(color(controller, atDocument: Vec2(70, 60)).g > 240)
        let during = color(controller, atDocument: Vec2(70, 260))
        #expect(during.r > 200 && during.g < 60)
        #expect(controller.editor.drawing.allElements[0].path?.bounds?.minY == 50)

        controller.pointer(.ended, at: view(100, 280))
        #expect(controller.editor.drawing.allElements[0].path?.bounds?.minY == 250)
        let after = color(controller, atDocument: Vec2(70, 260))
        #expect(after.r > 200 && after.g < 60)
        #expect(color(controller, atDocument: Vec2(70, 60)).g > 240)
    }

    @Test func theOriginalShowsOverItsGhost() {
        let controller = setUp()
        let editor = controller.editor
        let id = editor.drawing.allElements[0].id
        editor.select([id])
        editor.tool = .warp
        // Pulled down by a corner, so that the result reaches further.
        editor.setEffect(.envelope(Envelope(columns: 1, rows: 1)))
        var mesh = Envelope(columns: 1, rows: 1)
        for i in mesh.points.indices { mesh.points[i] += Vec2(0, 2) }
        editor.setEffect(.envelope(mesh))
        editor.closeEffectSession(apply: true)
        let height = editor.drawing.allElements[0].path!.bounds!.height
        let old = Vec2(100, 80), moved = old + Vec2(0, 2 * height)
        #expect(color(controller, atDocument: old).g > 240)
        #expect(color(controller, atDocument: moved).g < 60)
        editor.editSource(id)
        #expect(color(controller, atDocument: old).g < 60)
        // The result is only a faint picture now, which the reader above skips.
        let ops = controller.tiles.snapshot?.displayList(covering: Rect(x: 0, y: 0, width: 400, height: 400)).ops ?? []
        #expect(ops.contains { if case .pushGroup(let opacity, _, _, _) = $0 { opacity == 0.3 } else { false } })
        #expect(color(controller, atDocument: moved).g > 240)
        editor.finishSourceEdit()
        #expect(color(controller, atDocument: old).g > 240)
        #expect(color(controller, atDocument: moved).g < 60)
    }

    @Test func zoomingChangesResolutionWhenFarEnough() {
        let controller = setUp()
        let before = controller.tiles.pixelScale
        controller.zoom(by: 4)
        #expect(controller.tiles.pixelScale == before * 4)
        #expect(controller.tiles.tileCount < 80, "only what is visible is kept")
    }
}

@MainActor @Suite struct PreviewPictureTests {
    /// The preview is not in the tiles, so what its own picture leaves out is a hole in the drawing.
    @Test func followsTheViewAsItZoomsOut() async throws {
        var drawing = Drawing(size: Size2(400, 400))
        let image = drawing.addImage(ImageAsset(data: Data(), pixelSize: Size2(400, 400), mimeType: "image/png"))
        let id = drawing.append(Element(content: .image(image, .identity)))
        let editor = Editor(drawing: drawing)
        editor.select([id])
        let controller = CanvasController(editor: editor)
        controller.setViewSize(Size2(400, 400))

        var pixels = [UInt8](repeating: 255, count: 40 * 40 * 4)
        for y in 0..<40 {
            for x in 0..<40 where x < 20 { pixels.replaceSubrange((y * 40 + x) * 4..<(y * 40 + x) * 4 + 3, with: [0, 0, 0]) }
        }
        editor.beginTraceSession()
        let options = try #require(editor.traceSession).options
        editor.showTrace(await Tracer().trace(PixelBuffer(width: 40, height: 40, rgba: pixels), options), for: options)
        controller.zoom(by: 8)
        editor.setTrace(compares: true)
        editor.setTrace(compares: false)
        #expect(controller.lift.frame.width < 200)

        controller.zoom(by: 1.0 / 8)
        for _ in 0..<50 where controller.lift.frame.width < 390 {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(controller.lift.frame.width >= 390)
    }
}
