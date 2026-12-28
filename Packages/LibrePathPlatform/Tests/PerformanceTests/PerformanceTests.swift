import CoreGraphics
import Foundation
import InkCanvas
import InkCoreGraphics
import InkEditing
import InkFiles
import InkGeometry
import InkModel
import Testing

/// Timings against the targets in docs/REWRITE_PLAN.md. They only mean
/// something in an optimized build:
///
///     LIBREPATH_PERF=1 swift test -c release -Xswiftc -enable-testing --filter Performance
private let enabled = ProcessInfo.processInfo.environment["LIBREPATH_PERF"] != nil

/// A page of small filled and stroked curves on a grid.
private func stressDrawing(_ count: Int) -> Drawing {
    var drawing = Drawing(size: Size2(2000, 2000))
    let columns = Int(Double(count).squareRoot().rounded(.up))
    let cell = 2000 / Double(columns)
    for index in 0..<count {
        let rect = Rect(x: Double(index % columns) * cell, y: Double(index / columns) * cell,
                        width: cell * 0.8, height: cell * 0.8)
        let hue = Double(index % 17) / 17
        drawing.append(Element(content: .path(.oval(in: rect),
                                              Style(fill: .color(InkColor(red: hue, green: 0.4, blue: 1 - hue)),
                                                    stroke: LineStyle(width: 0.5)))))
    }
    return drawing
}

private func milliseconds(_ body: () throws -> Void) rethrows -> Double {
    let clock = ContinuousClock()
    let duration = try clock.measure(body)
    return Double(duration.components.seconds) * 1000 + Double(duration.components.attoseconds) / 1e15
}

private func report(_ name: String, _ value: Double, limit: Double) {
    print("PERF \(name): \(String(format: "%.3f", value)) ms (limit \(limit))")
    #expect(value < limit, "\(name)")
}

@MainActor @Suite(.enabled(if: enabled), .serialized) struct PerformanceTests {
    @Test func openingTenThousandPaths() throws {
        let data = try DocumentFiles.write(stressDrawing(10_000))
        var drawing = Drawing(size: Size2(1, 1))
        let time = try milliseconds { drawing = try DocumentFiles.read(data) }
        #expect(drawing.layers[0].elements.count == 10_000)
        report("open 10k paths", time, limit: 1000)
    }

    @Test func hitTestingTenThousandPaths() {
        let editor = Editor(drawing: stressDrawing(10_000))
        // The first tap builds the bounds cache.
        editor.pointer(.began, PointerEvent(Vec2(1, 1)))
        editor.pointer(.ended, PointerEvent(Vec2(1, 1)))
        let points = (0..<200).map { Vec2(Double($0 * 7919 % 2000), Double($0 * 6271 % 2000)) }
        let time = milliseconds {
            for point in points {
                editor.pointer(.began, PointerEvent(point))
                editor.pointer(.ended, PointerEvent(point))
            }
        }
        report("tap to select among 10k paths", time / Double(points.count), limit: 4)
    }

    @Test func undoingInABigDrawing() {
        let editor = Editor(drawing: stressDrawing(10_000))
        editor.select([editor.drawing.layers[0].elements[5000].id])
        editor.perform(.nudge(Vec2(10, 10)))
        let time = milliseconds { editor.undo() }
        report("undo with 10k paths", time, limit: 16)
    }

    @Test func draggingFiveHundredObjects() {
        let controller = CanvasController(editor: Editor(drawing: stressDrawing(500)))
        controller.setViewSize(Size2(1366, 1024))
        controller.renderImmediately()
        controller.editor.perform(.selectAll)
        let start = controller.viewport.toView(controller.editor.drawing.layers[0].elements[0].geometryCenter)
        controller.pointer(.began, at: start, tapCount: 1, modifiers: [], pressure: 1, device: .touch)
        controller.pointer(.moved, at: start + Vec2(20, 20), tapCount: 1, modifiers: [], pressure: 1, device: .touch)
        var time = 0.0
        for step in 0..<60 {
            time += milliseconds {
                controller.pointer(.moved, at: start + Vec2(Double(20 + step), 20), tapCount: 1, modifiers: [],
                                   pressure: 1, device: .touch)
            }
        }
        controller.pointer(.ended, at: start + Vec2(80, 20), tapCount: 1, modifiers: [], pressure: 1, device: .touch)
        report("drag step with 500 objects", time / 60, limit: 8.3)
    }

    @Test func renderingOneTile() {
        let snapshot = RenderSnapshot(drawing: stressDrawing(10_000), textEngine: CoreTextLayoutEngine(), cache: ImageCache())
        _ = snapshot.image(of: Rect(x: 0, y: 0, width: 1, height: 1), scale: 1)
        let time = milliseconds { _ = snapshot.image(of: Rect(x: 800, y: 800, width: 256, height: 256), scale: 2) }
        report("one 512px tile of 10k paths", time, limit: 40)
    }

    /// The legacy app recorded how long it took to draw each golden document.
    @Test(arguments: ["sample_space", "sample_toucan_in_the_shade", "sample_devilish"])
    func renderingComparedWithTheOldApp(name: String) throws {
        let fixtures = URL(filePath: #filePath).appending(path: "../../../../../Fixtures/Goldens").standardizedFileURL
        let drawing = try DocumentFiles.read(Data(contentsOf: fixtures.appending(path: "\(name).inkpad")))
        let json = try JSONSerialization.jsonObject(
            with: Data(contentsOf: fixtures.appending(path: "\(name).json"))) as! [String: Any]
        let legacy = (json["renderMilliseconds"] as! NSNumber).doubleValue
        let exporter = DrawingExporter()
        let scale = min(2, 1200 / max(drawing.size.width, drawing.size.height))
        _ = try exporter.image(drawing, scale: scale, background: .white)
        var best = Double.infinity
        for _ in 0..<5 {
            best = min(best, try milliseconds { _ = try exporter.image(drawing, scale: scale, background: .white) })
        }
        report("render \(name) (old app: \(legacy) ms)", best, limit: max(40, legacy * 1.5))
    }
}

extension Element {
    fileprivate var geometryCenter: Vec2 {
        ElementGeometry(drawing: Drawing(size: Size2(1, 1)), textEngine: PlaceholderTextLayoutEngine())
            .bounds(of: self)?.center ?? .zero
    }
}
