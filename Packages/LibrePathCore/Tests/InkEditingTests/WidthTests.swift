import Foundation
import InkGeometry
import InkModel
import Testing
@testable import InkEditing

@MainActor @Suite struct WidthTests {
    private static let taper = WidthPreset.taperEnd.profile!

    private func line(from a: Vec2 = Vec2(100, 100), to b: Vec2 = Vec2(300, 100), profile: WidthProfile? = nil) -> Element {
        Element(content: .path(.line(from: a, to: b), Style(stroke: LineStyle(width: 20, profile: profile))))
    }

    private func editor(_ elements: [Element], tool: ToolKind = .select) -> (Editor, [ElementID]) {
        let editor = makeEditor()
        editor.tool = tool
        let ids = elements.map { editor.drawing.append($0) }
        editor.select(Set(ids))
        return (editor, ids)
    }

    private func profile(_ editor: Editor, _ id: ElementID) -> WidthProfile? { editor.drawing.find(id)?.style?.stroke?.profile }

    // MARK: Pressure

    private func draw(_ editor: Editor, device: PointerDevice, pressure: (Double) -> Double = { _ in 1 },
                      pace: (Double) -> Double = { $0 }) {
        func event(_ i: Int) -> PointerEvent {
            let t = Double(i) / 60
            return PointerEvent(Vec2(100 + 400 * t, 200 + 20 * sin(t * 5)), pressure: pressure(t), device: device, time: pace(t))
        }
        editor.pointer(.began, event(0))
        for i in 1..<60 { editor.pointer(.moved, event(i)) }
        editor.pointer(.ended, event(60))
    }

    @Test func aPencilLineIsWiderWhereItWasPressedHarder() throws {
        let (editor, _) = editor([], tool: .freehand)
        editor.defaults.stroke.width = 10
        draw(editor, device: .pencil) { sin($0 * .pi) }
        let stroke = try #require(editor.selectedElements.first?.style?.stroke)
        let widths = WidthProfile.Curve(try #require(stroke.profile))
        #expect(widths.factors(at: 0.5).left > 0.9)
        #expect(widths.factors(at: 0).left < 0.45)
        #expect(widths.factors(at: 1).left < 0.45)
        #expect(stroke.cap == .round)
        #expect(stroke.profile!.stops.count < 20)
        editor.undo()
        #expect(!editor.canUndo)
    }

    @Test func aFingerDrawsAPlainLineUnlessSpeedCounts() throws {
        let (editor, _) = editor([], tool: .freehand)
        draw(editor, device: .touch)
        #expect(editor.selectedElements.first?.style?.stroke?.profile == nil)
        editor.options.widthSource = .speed
        // Slow at first, then ten times as fast.
        draw(editor, device: .touch) { _ in 1 } pace: { $0 < 0.5 ? $0 * 4 : 2 + ($0 - 0.5) * 0.4 }
        let widths = WidthProfile.Curve(try #require(editor.selectedElements.first?.style?.stroke?.profile))
        #expect(widths.factors(at: 0.2).left > widths.factors(at: 0.8).left + 0.3)
        editor.options.widthSource = .fixed
        draw(editor, device: .pencil) { $0 }
        #expect(editor.selectedElements.first?.style?.stroke?.profile == nil)
    }

    @Test func evenPressureNeedsNoProfile() {
        let (editor, _) = editor([], tool: .freehand)
        draw(editor, device: .pencil)
        #expect(editor.selectedElements.first?.style?.stroke?.profile == nil)
    }

    @Test func aGuessedPressureIsCorrectedLater() throws {
        let (editor, _) = editor([], tool: .freehand)
        editor.pointer(.began, PointerEvent(Vec2(100, 100), pressure: 1, device: .pencil, estimate: 7))
        for i in 1...40 { editor.pointer(.moved, PointerEvent(Vec2(100 + Double(i) * 5, 100), pressure: 1, device: .pencil, estimate: 7 + i)) }
        for i in 0...40 { editor.refinePressure(7 + i, to: 0.1) }
        editor.pointer(.ended, PointerEvent(Vec2(300, 100), pressure: 0.1, device: .pencil))
        #expect(try #require(editor.selectedElements.first?.style?.stroke?.profile).widest < 0.6)
    }

    // MARK: Commands

    @Test func reversingKeepsTheLook() {
        let (editor, ids) = editor([line(profile: Self.taper)])
        let before = editor.geometry.styleBounds(of: editor.drawing.find(ids[0])!)
        editor.perform(.reversePathDirection)
        #expect(profile(editor, ids[0]) == WidthPreset.taperStart.profile)
        #expect(editor.geometry.styleBounds(of: editor.drawing.find(ids[0])!) == before)
    }

    @Test func aMirroredLineSwapsItsSides() {
        let oneSided = WidthProfile([.init(0, left: 2, right: 0), .init(1, left: 1, right: 0)])!
        let (editor, ids) = editor([line(profile: oneSided)])
        editor.perform(.flip(.vertical))
        #expect(profile(editor, ids[0]) == oneSided.mirrored)
        editor.perform(.nudge(Vec2(5, 5)))
        #expect(profile(editor, ids[0]) == oneSided.mirrored)
    }

    @Test func cuttingSharesOutTheWidths() throws {
        let (editor, ids) = editor([line(profile: Self.taper)], tool: .scissors)
        editor.tap(Vec2(200, 100))
        let parts = editor.selectedElements.sorted { $0.path!.nodes[0].anchor.x < $1.path!.nodes[0].anchor.x }
        #expect(parts.count == 2 && parts.contains { $0.id == ids[0] })
        let first = try #require(parts.first?.style?.stroke?.profile), second = try #require(parts.last?.style?.stroke?.profile)
        #expect(first.stops.first?.left == 1)
        #expect(abs(first.stops.last!.left - 0.5) < 0.01)
        #expect(abs(second.stops.first!.left - 0.5) < 0.01)
        #expect(second.stops.last?.left == 0)
    }

    @Test func joiningKeepsEachPartsWidths() throws {
        let (editor, _) = editor([line(profile: Self.taper), line(from: Vec2(320, 100), to: Vec2(500, 100))])
        editor.perform(.joinPaths)
        let joined = try #require(editor.selectedElements.first)
        let widths = WidthProfile.Curve(try #require(joined.style?.stroke?.profile))
        let path = PathMeasure(try #require(joined.path))
        for share in [0.1, 0.3, 0.7, 0.9] {
            let x = path.place(at: share)!.point.x
            // The first line, moved to meet the second, tapers over 200 points; the second one is plain.
            if x < 280 { #expect(abs(widths.factors(at: share).left - (320 - x) / 200) < 0.12) }
            if x > 340 { #expect(widths.factors(at: share).left > 0.9) }
        }
    }

    @Test func outliningNeedsNoStrokeAfterwards() {
        var drawing = Drawing(size: Size2(400, 400))
        let id = drawing.append(line(profile: Self.taper))
        let editor = Editor(drawing: drawing, booleanEngine: StandInBooleans())
        editor.select([id])
        editor.perform(.outlineStroke)
        #expect(editor.selectedElements.first?.style?.stroke == nil)
        #expect(editor.selectedElements.first?.style?.fill == .color(.black))
    }

    @Test func dashesAndArrowsRestWhileTheWidthChanges() {
        var stroke = LineStyle(width: 4, dash: [5, 5], endArrow: .arrow1)
        stroke.profile = Self.taper
        let style = Style(stroke: stroke)
        #expect(style.visibleStroke?.hasArrow == false && style.visibleStroke?.dash == [])
        #expect(style.stroke?.hasArrow == true)
    }

    // MARK: Tool

    @Test func draggingOutwardsFromTheLineWidensItThere() throws {
        let (editor, ids) = editor([line()], tool: .width)
        editor.drag(Vec2(200, 105), Vec2(200, 125))
        let stops = try #require(profile(editor, ids[0])?.stops)
        #expect(stops.map(\.position) == [0, 0.5, 1])
        #expect(stops[1].left == 3 && stops[1].right == 3)
        #expect(stops[0].left == 1)
        editor.undo()
        #expect(profile(editor, ids[0]) == nil)
        #expect(!editor.canUndo)
    }

    @Test func optionWidensOneSideOnly() throws {
        let (editor, ids) = editor([line()], tool: .width)
        editor.pointer(.began, PointerEvent(Vec2(200, 105)))
        editor.pointer(.moved, PointerEvent(Vec2(200, 115), modifiers: .option))
        editor.pointer(.ended, PointerEvent(Vec2(200, 115), modifiers: .option))
        let stop = try #require(profile(editor, ids[0])?.stops[1])
        #expect(stop.left == 2 && stop.right == 1)
    }

    @Test func aTapAddsAStopAndADoubleTapRemovesIt() {
        let (editor, ids) = editor([line()], tool: .width)
        editor.tap(Vec2(150, 100))
        #expect(profile(editor, ids[0])?.stops.count == 3)
        editor.pointer(.began, PointerEvent(Vec2(150, 100), tapCount: 2))
        editor.pointer(.ended, PointerEvent(Vec2(150, 100), tapCount: 2))
        #expect(profile(editor, ids[0]) == nil)
    }

    @Test func aStopSlidesAlongThePathAndSnapsToTheMiddle() throws {
        let (editor, ids) = editor([line(profile: WidthProfile([.init(0, 1), .init(0.25, 2), .init(1, 1)]))], tool: .width)
        editor.drag(Vec2(150, 100), Vec2(202, 108))
        let stops = try #require(profile(editor, ids[0])?.stops)
        #expect(stops[1].position == 0.5 && stops[1].left == 2)
        // The ends stay.
        editor.drag(Vec2(100, 100), Vec2(160, 100))
        #expect(profile(editor, ids[0])?.stops.first?.position == 0)
    }

    @Test func aHairlineCanBecomeAsWideAsWanted() throws {
        let (editor, ids) = editor([Element(content: .path(.line(from: Vec2(100, 100), to: Vec2(300, 100)),
                                                           Style(stroke: LineStyle(width: 1))))], tool: .width)
        editor.drag(Vec2(200, 100), Vec2(200, 150))
        let stroke = try #require(editor.drawing.find(ids[0])?.style?.stroke)
        #expect(abs(stroke.width * stroke.profile!.stops[1].left - 101) < 1.1)
        #expect(abs(stroke.width * stroke.profile!.stops[0].left - 1) < 1e-6)
    }

    @Test func gripsShowOnlyWithTheTool() {
        let (editor, _) = editor([line(profile: Self.taper)], tool: .width)
        func grips() -> Int { editor.overlay().count { if case .grip = $0 { true } else { false } } }
        #expect(grips() == 4)
        editor.tool = .directSelect
        #expect(grips() == 0)
    }

    @Test func presetsAreAppliedAsAStyle() {
        let (editor, ids) = editor([line()])
        editor.apply(.strokeProfile(WidthPreset.lens.profile))
        #expect(WidthPreset(profile(editor, ids[0])) == .lens)
        #expect(editor.defaults.stroke.profile == WidthPreset.lens.profile)
        for preset in WidthPreset.allCases { #expect(WidthPreset(preset.profile) == preset) }
    }

    /// Widths going up and down `waves` times over `count` stops.
    private func wavy(_ count: Int, waves: Double) -> [WidthProfile.Stop] {
        (0..<count).map { i in
            let t = Double(i) / Double(count - 1)
            return WidthProfile.Stop(t, 0.6 + 0.35 * sin(t * waves * 2 * .pi))
        }
    }

    /// The width a reduced profile gives at `position`.
    private func width(_ stops: [WidthProfile.Stop], at position: Double) -> Double {
        guard let next = stops.firstIndex(where: { $0.position >= position }), next > 0 else { return stops[0].left }
        let a = stops[next - 1], b = stops[next]
        return a.left + (b.left - a.left) * (position - a.position) / (b.position - a.position)
    }

    @Test func aShortLineKeepsItsWidthsToTwoPercent() {
        let stops = wavy(400, waves: 3)
        let reduced = StrokeWidths.reduced(stops)
        #expect(reduced.count <= WidthProfile.maximumStops)
        for stop in stops { #expect(abs(width(reduced, at: stop.position) - stop.left) <= 0.02 + 1e-12) }
    }

    @Test func aLongLineKeepsAsManyWidthsAsItMay() {
        let stops = wavy(6000, waves: 12)
        let reduced = StrokeWidths.reduced(stops)
        #expect(reduced.count == WidthProfile.maximumStops)
        // Thirty stops over twelve waves cannot be exact, but the waves are all there.
        let worst = stops.map { abs(width(reduced, at: $0.position) - $0.left) }.max() ?? 1
        #expect(worst < 0.2)
        #expect(Set(reduced.map { $0.left > 0.6 }).count == 2)
    }
}
