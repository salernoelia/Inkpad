import CoreGraphics
import Foundation
import InkCoreGraphics
@testable import InkEditing
import InkGeometry
import InkModel
import QuartzCore
import Testing
@testable import InkCanvas

private struct Sample {
    var at: Vec2
    var pressure: Double
}

/// A loop that crosses itself, pressed harder and softer on the way.
private let loop: [Sample] = (0...260).map { i in
    let t = Double(i) / 260
    let turn = t * 2 * .pi * 1.4
    return Sample(at: Vec2(200 + 110 * cos(turn) + 60 * t, 200 + 90 * sin(turn * 2)), pressure: 0.25 + 0.7 * sin(t * 9) * sin(t * 9))
}

private struct Look: CustomTestStringConvertible {
    var testDescription: String
    var tool = ToolKind.freehand
    var device = PointerDevice.touch
    var setUp: @MainActor (Editor) -> Void = { _ in }
}

private let looks: [Look] = [
    Look(testDescription: "fixed width"),
    Look(testDescription: "fixed, round ends") { $0.defaults.stroke.cap = .round },
    Look(testDescription: "fixed, square ends and miter") {
        $0.defaults.stroke.cap = .square
        $0.defaults.stroke.join = .miter
    },
    Look(testDescription: "pressure", device: .pencil),
    Look(testDescription: "speed") { $0.options.widthSource = .speed },
    Look(testDescription: "translucent") {
        $0.defaults.stroke.color = InkColor(red: 0.8, green: 0, blue: 0.2, alpha: 0.4)
        $0.defaults.opacity = 0.7
    },
    Look(testDescription: "filled", tool: .closedFreehand) { $0.defaults.fill = .color(InkColor(red: 0.2, green: 0.5, blue: 0.9)) },
    Look(testDescription: "filled, translucent, pressure", tool: .closedFreehand, device: .pencil) {
        $0.defaults.fill = .color(InkColor(red: 0.2, green: 0.5, blue: 0.9, alpha: 0.5))
        $0.defaults.stroke.color = InkColor(red: 0, green: 0, blue: 0, alpha: 0.5)
    },
]

@MainActor private func canvas(_ look: Look) -> CanvasController {
    let editor = Editor(drawing: Drawing(size: Size2(400, 400)))
    let controller = CanvasController(editor: editor)
    controller.displayScale = 2
    controller.setViewSize(Size2(600, 600))
    // Two pixels to a document point, as in the pictures compared here.
    controller.zoomToActualSize()
    controller.renderImmediately()
    editor.tool = look.tool
    editor.defaults.stroke.width = 9
    look.setUp(editor)
    return controller
}

/// The samples as a view would send them: a few for every screen update, and
/// then where the pointer is expected to be.
@MainActor private func send(_ samples: [Sample], to controller: CanvasController, device: PointerDevice, lifting: Bool) {
    func pointer(_ phase: PointerPhase, _ i: Int) {
        controller.pointer(phase, at: controller.viewport.toView(samples[i].at), pressure: samples[i].pressure,
                           device: device, time: Double(i) / 240)
    }
    pointer(.began, 0)
    for first in stride(from: 1, to: samples.count, by: 4) {
        controller.batch {
            for i in first..<min(first + 4, samples.count) { pointer(.moved, i) }
        }
    }
    if lifting { pointer(.ended, samples.count - 1) }
}

/// The same samples given to an editor on its own, which rebuilds the whole
/// line in its preview with every one.
@MainActor private func plainEditor(_ look: Look, like controller: CanvasController, lifting: Bool,
                                    samples: [Sample] = loop) -> Editor {
    let editor = Editor(drawing: Drawing(size: Size2(400, 400)))
    editor.tool = look.tool
    editor.defaults.stroke.width = 9
    look.setUp(editor)
    editor.viewScale = controller.viewport.scale
    func event(_ i: Int) -> PointerEvent {
        PointerEvent(controller.viewport.toDocument(controller.viewport.toView(samples[i].at)), pressure: samples[i].pressure,
                     device: look.device, time: Double(i) / 240)
    }
    editor.pointer(.began, event(0))
    for i in 1..<samples.count { editor.pointer(.moved, event(i)) }
    if lifting { editor.pointer(.ended, event(samples.count - 1)) }
    return editor
}

private let side = 800
private let scale = 2.0

private func bitmap(_ body: (CGContext) -> Void) -> [UInt8] {
    var bytes = [UInt8](repeating: 0, count: side * side * 4)
    bytes.withUnsafeMutableBytes { buffer in
        let context = CGContext(data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8,
                                bytesPerRow: side * 4, space: DisplayListRenderer.colorSpace,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.translateBy(x: 0, y: Double(side))
        context.scaleBy(x: 1, y: -1)
        body(context)
    }
    return bytes
}

private func draw(_ image: CGImage, in frame: CGRect, _ context: CGContext) {
    context.saveGState()
    context.translateBy(x: frame.minX, y: frame.maxY)
    context.scaleBy(x: 1, y: -1)
    context.draw(image, in: CGRect(origin: .zero, size: frame.size))
    context.restoreGState()
}

/// Puts the ink layers together as the screen does, opacity applying to each
/// layer with all that is in it. The context is in document coordinates.
@MainActor private func composite(_ layer: CALayer, in context: CGContext) {
    context.saveGState()
    if layer.opacity < 1 {
        context.setAlpha(CGFloat(layer.opacity))
        context.beginTransparencyLayer(auxiliaryInfo: nil)
    }
    if let shape = layer as? CAShapeLayer, let path = shape.path, let color = shape.fillColor {
        context.addPath(path)
        context.setFillColor(color)
        context.fillPath(using: shape.fillRule == .evenOdd ? .evenOdd : .winding)
    }
    if let contents = layer.contents { draw(contents as! CGImage, in: layer.frame, context) }
    for sublayer in layer.sublayers ?? [] { composite(sublayer, in: context) }
    if layer.opacity < 1 { context.endTransparencyLayer() }
    context.restoreGState()
}

@MainActor private func picture(ofInk controller: CanvasController) -> [UInt8] {
    bitmap { context in
        let scale = controller.viewport.scale * controller.displayScale
        context.scaleBy(x: scale, y: scale)
        // Bitmaps are drawn one pixel to one pixel, as in a tile.
        context.interpolationQuality = .none
        composite(controller.inkRoot, in: context)
    }
}

/// The picture the lift layer would show of the preview.
@MainActor private func picture(ofPreview editor: Editor, scale: Double) throws -> [UInt8] {
    let area = Rect(x: 0, y: 0, width: Double(side) / scale, height: Double(side) / scale)
    var geometry = editor.geometry
    geometry.tolerance = ElementGeometry.tolerance(forScale: scale, coarse: true)
    let snapshot = RenderSnapshot(drawing: editor.drawing, textEngine: editor.textEngine, cache: ImageCache())
    let list = DisplayListBuilder(geometry: geometry).build(editor.preview.additions)
    let image = try #require(snapshot.image(of: area, scale: scale, list: list))
    return bitmap { draw(image, in: CGRect(x: 0, y: 0, width: side, height: side), $0) }
}

/// Pixels of one picture that nothing within a pixel of them in the other
/// comes near, as a share of those painted. Antialiasing does not count.
private func difference(_ a: [UInt8], _ b: [UInt8]) -> (share: Double, painted: Int) {
    func near(_ a: [UInt8], _ b: [UInt8], _ x: Int, _ y: Int) -> Bool {
        let i = (y * side + x) * 4
        for dy in -1...1 {
            for dx in -1...1 {
                let u = x + dx, v = y + dy
                guard u >= 0, v >= 0, u < side, v < side else { continue }
                let j = (v * side + u) * 4
                if (0..<4).allSatisfy({ abs(Int(a[i + $0]) - Int(b[j + $0])) <= 64 }) { return true }
            }
        }
        return false
    }
    var painted = 0, wrong = 0
    for y in 0..<side {
        for x in 0..<side {
            let i = (y * side + x) * 4 + 3
            guard a[i] > 0 || b[i] > 0 else { continue }
            painted += 1
            if !near(a, b, x, y) || !near(b, a, x, y) { wrong += 1 }
        }
    }
    return (Double(wrong) / Double(max(1, painted)), painted)
}

@MainActor @Suite struct LiveInkTests {
    @Test(arguments: looks)
    fileprivate func looksLikeTheWholeLineDrawnAtOnce(look: Look) throws {
        let controller = canvas(look)
        send(loop, to: controller, device: look.device, lifting: false)
        #expect(controller.liveInk != nil && controller.editor.preview.isEmpty)
        #expect(controller.lift.contents == nil)
        let plain = plainEditor(look, like: controller, lifting: false)
        // Core Graphics strokes a long path in runs, which darkens a faint
        // line where two of them cross. The finished line has no such marks, so
        // the comparison is with the line drawn solid and made faint as a whole.
        if look.testDescription == "translucent" {
            plain.preview.additions = plain.preview.additions.map { line in
                var solid = line
                solid.style?.stroke?.color.alpha = 1
                solid.opacity = 1
                return Element(content: .group([solid]), opacity: line.opacity * (line.style?.stroke?.color.alpha ?? 1))
            }
        }
        let result = difference(picture(ofInk: controller), try picture(ofPreview: plain, scale: controller.viewport.scale * 2))
        print("LIVEINK \(look.testDescription): \(result.share) of \(result.painted)")
        #expect(result.painted > 5000)
        #expect(result.share < 0.002, "\(look.testDescription): \(result.share) of \(result.painted)")
    }

    @Test(arguments: looks)
    fileprivate func theCommittedLineIsTheSame(look: Look) throws {
        let controller = canvas(look)
        send(loop, to: controller, device: look.device, lifting: true)
        let drawn = try #require(controller.editor.drawing.layers[0].elements.first)
        let plain = plainEditor(look, like: controller, lifting: true)
        let expected = try #require(plain.drawing.layers[0].elements.first)
        #expect(drawn.content == expected.content)
        #expect(drawn.opacity == expected.opacity)
    }

    /// Changing the zoom in the middle of a stroke paints it again, sharp.
    @Test func zoomingPaintsTheStrokeAgain() throws {
        let look = looks[3]
        let controller = canvas(look)
        send(Array(loop.prefix(200)), to: controller, device: look.device, lifting: false)
        controller.zoom(by: 0.8)
        let i = 200
        controller.pointer(.moved, at: controller.viewport.toView(loop[i].at), pressure: loop[i].pressure,
                           device: look.device, time: Double(i) / 240)
        let plain = plainEditor(look, like: controller, lifting: false, samples: Array(loop.prefix(201)))
        let result = difference(picture(ofInk: controller), try picture(ofPreview: plain, scale: controller.viewport.scale * 2))
        print("LIVEINK zoomed: \(result.share) of \(result.painted)")
        #expect(result.share < 0.002, "\(result.share)")
    }

    @Test func inkStaysUntilTheTilesShowTheStroke() async throws {
        let controller = canvas(looks[0])
        // Every tile is drawn in the background, so that there is a wait.
        controller.tiles.synchronousLimit = 0
        send(loop, to: controller, device: .touch, lifting: true)
        #expect(controller.liveInk == nil && controller.heldInk.count == 1)
        #expect(controller.inkRoot.sublayers?.count == 1)
        #expect(!controller.tiles.isUpToDate)
        for _ in 0..<500 where !controller.heldInk.isEmpty {
            #expect(!controller.tiles.isUpToDate)
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(controller.tiles.isUpToDate && controller.heldInk.isEmpty)
        #expect(controller.inkRoot.sublayers?.isEmpty ?? true)
    }

    @Test func theNextStrokeKeepsTheOneStillWaiting() async throws {
        let controller = canvas(looks[0])
        controller.tiles.synchronousLimit = 0
        send(loop, to: controller, device: .touch, lifting: true)
        send(Array(loop.prefix(40)), to: controller, device: .touch, lifting: false)
        #expect(controller.heldInk.count == 1 && controller.liveInk != nil)
        for _ in 0..<500 where !controller.heldInk.isEmpty { try await Task.sleep(for: .milliseconds(5)) }
        #expect(controller.heldInk.isEmpty && controller.liveInk != nil)
        #expect(controller.inkRoot.sublayers?.count == 1)
    }

    @Test(arguments: [true, false])
    func aCancelledStrokeLeavesNothing(byKey: Bool) {
        let controller = canvas(looks[6])
        send(loop, to: controller, device: .touch, lifting: false)
        if byKey {
            controller.handle(.escape)
        } else {
            controller.editor.pointer(.cancelled, PointerEvent(.zero))
        }
        #expect(controller.liveInk == nil && controller.heldInk.isEmpty)
        #expect(controller.inkRoot.sublayers?.isEmpty ?? true)
        #expect(controller.editor.drawing.layers[0].elements.isEmpty)
    }

    @Test func aBatchDeliversEverySampleAndTellsOnce() throws {
        let controller = canvas(looks[0])
        var told = 0
        controller.onChange = { _ in told += 1 }
        func at(_ x: Double) -> Vec2 { controller.viewport.toView(Vec2(x, 100)) }
        controller.pointer(.began, at: at(10))
        #expect(told == 1)
        controller.batch {
            for i in 1...8 { controller.pointer(.moved, at: at(10 + Double(i) * 10)) }
            controller.predict([at(100), at(110)])
            #expect(told == 1)
        }
        #expect(told == 2)
        let live = try #require(controller.editor.liveStroke)
        #expect(live.points.count == 9 && live.predicted.count == 2)
        controller.pointer(.ended, at: at(90))
        #expect(told == 3)
    }

    @Test(arguments: ["dash", "brush", "mirror", "shadow"])
    func otherLooksKeepThePreview(name: String) throws {
        let controller = canvas(looks[0])
        let editor = controller.editor
        switch name {
        case "dash": editor.defaults.stroke.dash = [12, 12]
        case "brush": editor.defaults.stroke.brush = PathBrush(pattern: PatternID("preset.dots"))
        case "shadow": editor.defaults.shadowVisible = true
        default:
            editor.tool = .mirror
            editor.tool = .freehand
            #expect(editor.guide != nil)
        }
        send(loop, to: controller, device: .touch, lifting: false)
        #expect(editor.liveStroke == nil && controller.liveInk == nil)
        #expect(!editor.preview.additions.isEmpty)
        #expect(controller.lift.contents != nil)
    }

    @Test func aSettingChangedMidStrokeFallsBackToThePreview() {
        let controller = canvas(looks[0])
        send(Array(loop.prefix(100)), to: controller, device: .touch, lifting: false)
        controller.editor.defaults.stroke.dash = [12, 12]
        controller.pointer(.moved, at: controller.viewport.toView(loop[100].at))
        #expect(controller.liveInk == nil && controller.editor.liveStroke == nil)
        #expect(controller.lift.contents != nil)
    }

    @Test func theLiftPictureDrawnInBandsIsTheSame() throws {
        var elements: [Element] = []
        for i in 0..<300 {
            let at = Vec2(Double(i * 37 % 360), Double(i * 53 % 360))
            var element = Element(content: .path(.oval(in: Rect(x: at.x, y: at.y, width: 60, height: 40)),
                                                 Style(fill: .color(InkColor(red: 0.1, green: Double(i % 7) / 7, blue: 0.5, alpha: 0.6)),
                                                       stroke: LineStyle(width: 3))))
            if i % 50 == 0 { element.shadow = DropShadow() }
            elements.append(element)
        }
        let snapshot = RenderSnapshot(drawing: Drawing(size: Size2(400, 400)), textEngine: CoreTextLayoutEngine(),
                                      cache: ImageCache())
        let geometry = ElementGeometry(drawing: snapshot.drawing, textEngine: snapshot.textEngine)
        let builder = DisplayListBuilder(geometry: geometry)
        let area = Rect(x: 0, y: 0, width: 400, height: 400)
        let banded = try #require(LiftPicture.image(of: elements, bounds: elements.map { geometry.styleBounds(of: $0) },
                                                    in: area, scale: scale, builder: builder, snapshot: snapshot))
        let whole = try #require(snapshot.image(of: area, scale: scale, list: builder.build(elements)))
        let frame = CGRect(x: 0, y: 0, width: side, height: side)
        let a = bitmap { draw(banded, in: frame, $0) }, b = bitmap { draw(whole, in: frame, $0) }
        let off = zip(a, b).count { abs(Int($0) - Int($1)) > 3 }
        #expect(off == 0, "\(off)")
    }
}
