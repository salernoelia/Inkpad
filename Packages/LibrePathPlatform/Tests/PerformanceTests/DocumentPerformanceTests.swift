import CoreGraphics
import Foundation
import InkCanvas
import InkCoreGraphics
@testable import InkEditing
import InkFiles
import InkGeometry
import InkModel
import Testing

/// Timings of everyday work in one real document, to compare before and after
/// a change. Nothing is asserted; the numbers are printed.
///
///     LIBREPATH_PERF_DOC=/path/to/file.librepath swift test -c release -Xswiftc -enable-testing --filter DocumentPerformance
private let documentPath = ProcessInfo.processInfo.environment["LIBREPATH_PERF_DOC"]

private func milliseconds(_ body: () throws -> Void) rethrows -> Double {
    let clock = ContinuousClock()
    let duration = try clock.measure(body)
    return Double(duration.components.seconds) * 1000 + Double(duration.components.attoseconds) / 1e15
}

/// The fastest of a few runs, which says most about the code itself.
private func best(of runs: Int = 5, _ body: () throws -> Void) rethrows -> Double {
    var result = Double.infinity
    for _ in 0..<runs { result = min(result, try milliseconds(body)) }
    return result
}

private func note(_ name: String, _ value: Double) {
    print("DOCPERF \(name): \(String(format: "%.2f", value)) ms")
}

@MainActor @Suite(.enabled(if: documentPath != nil), .serialized) struct DocumentPerformanceTests {
    let data: Data
    let drawing: Drawing
    /// Where the artwork is, which need not be on the page.
    let content: Rect

    init() throws {
        data = try Data(contentsOf: URL(filePath: documentPath ?? ""))
        drawing = try DocumentFiles.read(data)
        let geometry = ElementGeometry(drawing: drawing, textEngine: CoreTextLayoutEngine())
        let all = geometry.bounds(of: drawing.layers.flatMap(\.elements)) ?? Rect(origin: .zero, size: drawing.size)
        // The first object stands for the busy part of the drawing.
        let first = drawing.layers.flatMap(\.elements).first.flatMap { geometry.bounds(of: $0) } ?? all
        content = first.intersection(Rect(origin: .zero, size: drawing.size).expanded(by: max(drawing.size.width, drawing.size.height))) ?? all
    }

    private func controller() -> CanvasController {
        let controller = CanvasController(editor: Editor(drawing: drawing))
        controller.displayScale = 2
        controller.setViewSize(Size2(1366, 1024))
        // Bring the artwork to the middle of the view.
        controller.pan(by: Vec2(683, 512) - controller.viewport.toView(content.center))
        controller.renderImmediately()
        return controller
    }

    @Test func opening() throws {
        note("open", try best(of: 3) { _ = try DocumentFiles.read(data) })
    }

    @Test func saving() throws {
        note("save", try best(of: 3) { _ = try DocumentFiles.write(drawing) })
        note("save thumbnail only", try best(of: 3) { _ = try DrawingExporter().thumbnail(drawing) })
    }

    @Test func exporting() throws {
        note("export png 1x", try best(of: 3) { _ = try DrawingExporter().png(drawing, scale: 1) })
        note("export svg", try best(of: 3) { _ = try DocumentFiles.svg(drawing) })
    }

    @Test func firstDisplay() {
        // Everything from a drawing in memory to a full screen of tiles.
        note("first display", milliseconds { _ = controller() })
    }

    @Test func redrawingTheScreen() {
        let controller = controller()
        note("redraw all tiles", best { controller.refresh() })
        controller.zoom(by: 4)
        controller.refresh()
        note("redraw all tiles, zoomed 4x", best { controller.refresh() })
        controller.zoom(by: 4)
        controller.refresh()
        note("redraw all tiles, zoomed 16x", best { controller.refresh() })
    }

    @Test func renderingOneTile() {
        let snapshot = RenderSnapshot(drawing: drawing, textEngine: CoreTextLayoutEngine(), cache: ImageCache())
        let middle = content.center
        note("snapshot bounds", milliseconds { _ = snapshot.displayList(covering: Rect(x: 0, y: 0, width: 1, height: 1)) })
        for scale in [1.0, 4.0, 16.0] {
            let span = 512 / scale
            let rect = Rect(x: middle.x - span / 2, y: middle.y - span / 2, width: span, height: span)
            note("one tile at \(Int(scale))x", best { _ = snapshot.image(of: rect, scale: scale) })
        }
    }

    @Test func tapping() {
        let editor = Editor(drawing: drawing)
        note("first tap", milliseconds {
            editor.pointer(.began, PointerEvent(Vec2(1, 1)))
            editor.pointer(.ended, PointerEvent(Vec2(1, 1)))
        })
        let points = (0..<40).map {
            Vec2(content.minX + Double($0 * 7919 % 1000) / 1000 * content.width, content.minY + Double($0 * 6271 % 1000) / 1000 * content.height)
        }
        let time = milliseconds {
            for point in points {
                editor.pointer(.began, PointerEvent(point))
                editor.pointer(.ended, PointerEvent(point))
            }
        }
        note("tap to select", time / Double(points.count))
        let hover = milliseconds { for point in points { editor.hover(at: point) } }
        note("hover", hover / Double(points.count))
    }

    @Test func selectingEverything() {
        let controller = controller()
        note("select all, with redraw", milliseconds { controller.editor.perform(.selectAll) })
        note("overlay of everything", best { _ = controller.editor.overlay() })
        note("pan step with everything selected", best { controller.pan(by: Vec2(1, 0)) })
        note("select none", milliseconds { controller.editor.perform(.selectNone) })
    }

    @Test func draggingEverything() {
        let controller = controller()
        controller.editor.perform(.selectAll)
        guard let bounds = controller.editor.selectionBounds else { return }
        // Somewhere that is painted, so that the drag picks up the selection.
        var start = controller.viewport.toView(bounds.center)
        outer: for row in 1..<20 {
            for column in 1..<20 {
                let point = Vec2(bounds.minX + bounds.width * Double(column) / 20, bounds.minY + bounds.height * Double(row) / 20)
                if controller.editor.pickElement(at: point) != nil {
                    start = controller.viewport.toView(point)
                    break outer
                }
            }
        }
        controller.pointer(.began, at: start, device: .touch)
        note("drag start", milliseconds { controller.pointer(.moved, at: start + Vec2(20, 20), device: .touch) })
        var time = 0.0
        for step in 0..<30 {
            time += milliseconds { controller.pointer(.moved, at: start + Vec2(Double(20 + step), 20), device: .touch) }
        }
        note("drag step", time / 30)
        note("drag end", milliseconds { controller.pointer(.ended, at: start + Vec2(50, 20), device: .touch) })
        note("undo move of everything", milliseconds { controller.editor.undo() })
        note("redo move of everything", milliseconds { controller.editor.redo() })
    }

    @Test func editingOneObject() {
        let controller = controller()
        guard let element = drawing.layers.flatMap(\.elements).max(by: { $0.nodeTotal < $1.nodeTotal }) else { return }
        note("select biggest object", milliseconds { controller.editor.select([element.id]) })
        note("nudge biggest object", best { controller.editor.perform(.nudge(Vec2(1, 0))) })
        note("undo nudge", milliseconds { controller.editor.undo() })
        note("invert colors of biggest object", milliseconds { controller.editor.perform(.invertColors) })
        note("delete biggest object", milliseconds { controller.editor.perform(.delete) })
        note("undo delete", milliseconds { controller.editor.undo() })
    }

    @Test func editingOnePartOfAGroup() {
        let controller = controller()
        var parts: [Element] = []
        for element in drawing.layers.flatMap(\.elements) {
            element.children?.forEach { $0.forEachDescendant { if $0.children == nil { parts.append($0) } } }
        }
        guard let element = parts.filter({ $0.nodeTotal > 0 }).min(by: { $0.nodeTotal < $1.nodeTotal }) else { return }
        controller.editor.select([element.id])
        note("nudge smallest part of a group", best { controller.editor.perform(.nudge(Vec2(1, 0))) })
        note("undo nudge of a part", milliseconds { controller.editor.undo() })
    }

    /// Repeats one piece of work for a few seconds, for a profiler to watch:
    ///
    ///     LIBREPATH_PERF_LOOP=redraw ... --filter DocumentPerformanceTests/profiling
    @Test(.enabled(if: ProcessInfo.processInfo.environment["LIBREPATH_PERF_LOOP"] != nil)) func profiling() throws {
        let name = ProcessInfo.processInfo.environment["LIBREPATH_PERF_LOOP"] ?? ""
        let controller = controller()
        let editor = controller.editor
        let biggest = drawing.layers.flatMap(\.elements).max(by: { $0.nodeTotal < $1.nodeTotal })
        var step = 0
        let end = ContinuousClock.now + .seconds(8)
        if name == "drag" {
            editor.perform(.selectAll)
            controller.pointer(.began, at: Vec2(683, 512), device: .touch)
        }
        while ContinuousClock.now < end {
            step += 1
            switch name {
            case "open": _ = try DocumentFiles.read(data)
            case "save": _ = try DocumentFiles.write(drawing)
            case "svg": _ = try DocumentFiles.svg(drawing)
            case "redraw": controller.refresh()
            case "nudge":
                if step == 1, let biggest { editor.select([biggest.id]) }
                editor.perform(.nudge(Vec2(step % 2 == 0 ? 1 : -1, 0)))
            case "undo":
                if step == 1 { editor.perform(.selectAll) }
                editor.perform(.nudge(Vec2(1, 0)))
                editor.undo()
            case "drag": controller.pointer(.moved, at: Vec2(683 + Double(step % 50), 540), device: .touch)
            case "overlay":
                if step == 1 { editor.perform(.selectAll) }
                controller.pan(by: Vec2(step % 2 == 0 ? 1 : -1, 0))
            case "tap":
                let point = Vec2(content.minX + Double(step * 7919 % 1000) / 1000 * content.width,
                                 content.minY + Double(step * 6271 % 1000) / 1000 * content.height)
                editor.pointer(.began, PointerEvent(point))
                editor.pointer(.ended, PointerEvent(point))
                editor.hover(at: point)
            default: return
            }
        }
    }

    /// What the bars and panels ask the editor every time they are drawn again.
    @Test func answeringThePanels() {
        let editor = Editor(drawing: drawing, textEngine: CoreTextLayoutEngine(), booleanEngine: CGPathBooleanEngine())
        editor.perform(.selectAll)
        note("panels: selection outline", best { _ = editor.selectionOutline })
        note("panels: action bar and its buttons", best {
            guard let bar = editor.actionBar else { return }
            for section in editor.sections(of: bar) { for action in section { _ = editor.isAvailable(action) } }
            for menu in bar.submenus where editor.offers(menu) {
                for action in menu.allActions { _ = editor.isAvailable(action) }
            }
        })
        note("panels: every menu action", best { for action in MenuAction.allCases { _ = editor.isAvailable(action) } })
        note("panels: inspected style", best { _ = editor.inspectedStyle })
        if let one = drawing.layers.flatMap(\.elements).first {
            editor.select([one.id])
            note("panels: every menu action, one object", best { for action in MenuAction.allCases { _ = editor.isAvailable(action) } })
        }
    }

    @Test func zoomingAndPanning() {
        let controller = controller()
        note("pan step", best { controller.pan(by: Vec2(3, 0)) })
        note("zoom step", best { controller.zoom(by: 1.01) })
    }
}

/// A long line drawn by hand, on an empty page. Needs no document.
///
///     LIBREPATH_PERF=1 swift test -c release -Xswiftc -enable-testing --filter FreehandPerformance
@MainActor @Suite(.enabled(if: ProcessInfo.processInfo.environment["LIBREPATH_PERF"] != nil || documentPath != nil), .serialized)
struct FreehandPerformanceTests {
    /// A scribble that keeps winding outwards over most of the view.
    static func point(_ index: Int) -> Vec2 {
        let turn = Double(index) * 0.02
        let radius = 40 + Double(index) * 0.12
        return Vec2(683 + cos(turn) * radius + sin(turn * 7.3) * 12, 512 + sin(turn) * radius * 0.7 + cos(turn * 5.1) * 12)
    }

    /// Feeds the samples the way the pad does: a bundle of them for every
    /// screen update, followed by where the pen is expected to go.
    static func draw(_ tool: ToolKind, samples: Int, pencil: Bool, report: Bool = true) {
        let controller = CanvasController(editor: Editor(drawing: Drawing(size: Size2(1024, 768)),
                                                         textEngine: CoreTextLayoutEngine()))
        controller.displayScale = 2
        controller.setViewSize(Size2(1366, 1024))
        controller.renderImmediately()
        controller.editor.tool = tool
        controller.editor.defaults.fill = .color(InkColor(red: 0.2, green: 0.5, blue: 0.9))
        let device: PointerDevice = pencil ? .pencil : .touch
        // A long line winds over the same ground again, so that it stays in view.
        func place(_ index: Int) -> Vec2 { point(index % 3000) + Vec2(Double(index / 3000) * 9, 0) }
        controller.pointer(.began, at: place(0), pressure: 0.5, device: device)
        var spans: [Double] = []
        var time = 0.0
        for last in stride(from: 4, through: samples, by: 4) {
            time += milliseconds {
                controller.batch {
                    for index in (last - 3)...last {
                        controller.pointer(.moved, at: place(index), pressure: 0.3 + Double(index % 50) / 100, device: device,
                                           time: Double(index) / 240, estimate: pencil ? index : nil)
                    }
                    controller.predict([place(last + 1), place(last + 2)])
                }
                // A Pencil makes good its guesses a little later.
                if pencil, last > 12 {
                    for index in (last - 11)...(last - 8) {
                        controller.editor.refinePressure(index, to: 0.3 + Double(index % 50) / 100)
                    }
                }
            }
            if last % 500 == 0 {
                spans.append(time / 500)
                time = 0
            }
        }
        let end = milliseconds { controller.pointer(.ended, at: place(samples), device: device) }
        guard report else { return }
        let name = "\(tool == .closedFreehand ? "filled" : "open") freehand, \(pencil ? "pencil" : "finger")"
        let shown = spans.count > 6 ? [spans[5], spans[spans.count - 1]] : spans
        print("DOCPERF   \(name), \(samples) samples: \(shown.map { String(format: "%.3f", $0) }.joined(separator: " ")) ms, end \(String(format: "%.1f", end)) ms")
    }

    @Test func drawingALongLine() {
        for pencil in [false, true] {
            Self.draw(.freehand, samples: 3000, pencil: pencil)
            Self.draw(.freehand, samples: 10_000, pencil: pencil)
        }
    }

    @Test func drawingALongFilledShape() {
        for pencil in [false, true] {
            Self.draw(.closedFreehand, samples: 3000, pencil: pencil)
            Self.draw(.closedFreehand, samples: 10_000, pencil: pencil)
        }
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["LIBREPATH_PERF_LOOP"] == "freehand")) func profiling() {
        let end = ContinuousClock.now + .seconds(10)
        while ContinuousClock.now < end { Self.draw(.closedFreehand, samples: 2000, pencil: true, report: false) }
    }
}

extension Element {
    fileprivate var nodeTotal: Int {
        switch content {
        case .path(let path, _): path.nodes.count
        case .compoundPath(let paths, _): paths.reduce(0) { $0 + $1.nodes.count }
        default: (children ?? []).reduce(0) { $0 + $1.nodeTotal }
        }
    }
}
