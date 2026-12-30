import Foundation
@testable import InkEditing
import InkGeometry
import InkModel
import Testing

@MainActor @Suite struct LiveStrokeTests {
    private func event(_ i: Int, estimate: Int? = nil) -> PointerEvent {
        let x = Double(i)
        return PointerEvent(Vec2(20 + x * 2 + sin(x / 3), 100 + 30 * sin(x / 11)), pressure: 0.2 + 0.6 * abs(sin(x / 7)),
                            device: .pencil, time: x / 240 + 0.002 * sin(x), estimate: estimate)
    }

    /// Every width the live stroke holds, against the same averaging done over
    /// the whole stroke at once, as the finished line has it before it is
    /// reduced to a few stops.
    private func expected(_ samples: [StrokeSample], _ widths: StrokeWidths) -> [Double] {
        var distances = [0.0]
        for (a, b) in zip(samples, samples.dropFirst()) {
            distances.append(distances[distances.count - 1] + a.point.distance(to: b.point))
        }
        let raw = samples.indices.map {
            widths.source == .pressure ? samples[$0].pressure : widths.slowness(at: $0, samples, distances)
        }
        return samples.indices.map { i in
            let near = samples.indices.filter { abs(distances[$0] - distances[i]) <= widths.reach }
            return widths.factor(near.reduce(0) { $0 + raw[$1] } / Double(near.count))
        }
    }

    @Test(arguments: [StrokeWidthSource.pressure, .speed])
    func widthsAreThoseOfTheWholeStroke(source: StrokeWidthSource) throws {
        let editor = makeEditor()
        editor.tool = .freehand
        editor.options.widthSource = source
        editor.pointer(.began, event(0))
        editor.startLiveStroke()
        let live = try #require(editor.liveStroke)
        var painted: [Double] = []
        for i in 1...150 {
            editor.pointer(.moved, event(i))
            if i % 4 == 0 { editor.predict([event(i + 1).location, event(i + 2).location]) }
            // What was once final never changes again.
            #expect(Array(live.factors.prefix(painted.count)) == painted)
            painted = Array(live.factors.prefix(live.finalCount))
        }
        guard case .stroke(let samples)? = editor.gesture?.kind else { return #expect(Bool(false)) }
        let widths = StrokeWidths(source: source, thin: editor.options.thinEnd, scale: editor.viewScale)
        #expect(live.points == samples.map(\.point))
        #expect(live.finalCount > 130)
        for (a, b) in zip(live.factors, expected(samples, widths)) { #expect(abs(a - b) < 1e-9) }
    }

    @Test func aGuessedPressureHoldsBackOnlySoLong() throws {
        let editor = makeEditor()
        editor.tool = .freehand
        editor.pointer(.began, event(0))
        editor.startLiveStroke()
        let live = try #require(editor.liveStroke)
        editor.pointer(.moved, event(1, estimate: 1))
        for i in 2...30 { editor.pointer(.moved, event(i)) }
        #expect(live.finalCount < 2)
        editor.refinePressure(1, to: 0.9)
        #expect(live.finalCount > 20)
        editor.pointer(.moved, event(31, estimate: 31))
        for i in 32...150 { editor.pointer(.moved, event(i)) }
        #expect(live.finalCount > 130)
    }

    @Test(arguments: [ToolKind.freehand, .closedFreehand])
    func theLineDrawnIsTheSameAsWithoutIt(tool: ToolKind) throws {
        func draw(live: Bool) throws -> Element {
            let editor = makeEditor()
            editor.tool = tool
            editor.pointer(.began, event(0, estimate: 0))
            if live { editor.startLiveStroke() }
            for i in 1...120 {
                editor.pointer(.moved, event(i, estimate: i))
                if i % 4 == 0 { editor.predict([event(i + 1).location]) }
                if i > 6 { editor.refinePressure(i - 6, to: 0.5) }
            }
            editor.pointer(.ended, event(121))
            #expect(editor.liveStroke == nil)
            return try #require(editor.elements.first)
        }
        let plain = try draw(live: false), shown = try draw(live: true)
        #expect(plain.content == shown.content)
        #expect(shown.style?.stroke?.profile != nil)
    }

    @Test func theEraserAndOtherToolsHaveNone() {
        let editor = makeEditor()
        for tool in [ToolKind.eraser, .rectangle, .select] {
            editor.tool = tool
            editor.pointer(.began, event(0))
            editor.startLiveStroke()
            #expect(editor.liveStroke == nil)
            editor.pointer(.cancelled, event(0))
        }
    }
}
