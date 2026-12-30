import CoreGraphics
import Foundation
import InkCoreGraphics
import InkEditing
import InkGeometry
import InkModel
import Testing

/// Applying effects to a patterned shape, or flattening it, leaves plain outlines that look the same.
@MainActor @Suite struct AppliedPatternTests {
    private static let pattern = PatternID("test.tile")

    /// A filled disc and a stroked line, so that both have to be cut at the edge.
    private static let tile = PatternTile(name: "Tile", elements: [
        Element(id: ElementID(1), content: .path(.oval(in: Rect(x: 4, y: 4, width: 18, height: 14)),
                                                 Style(fill: .color(InkColor(red: 0.1, green: 0.3, blue: 0.9))))),
        Element(id: ElementID(2), content: .path(PathData(points: [Vec2(2, 26), Vec2(28, 20)], closed: false),
                                                 Style(stroke: LineStyle(width: 3, color: InkColor(red: 0.9, green: 0.2, blue: 0.1))))),
    ], size: Size2(30, 30))

    nonisolated private static let effects: [Effect.Kind] = [
        .warp(Warp(.flag, bend: 0.5)), .twirl(angle: 0.6), .roughen(size: 6, detail: 8, smooth: false, seed: 3),
        .zigzag(amplitude: 5, ridges: 4, smooth: true), .puckerBloat(amount: 0.3), .roundCorners(radius: 30),
        .offset(distance: 12, join: .round), .offset(distance: -12, join: .miter),
    ]

    private func editor(_ element: Element) -> Editor {
        var drawing = Drawing(size: Size2(400, 300))
        drawing.patterns[Self.pattern] = Self.tile
        let id = drawing.append(element)
        let editor = Editor(drawing: drawing, textEngine: CoreTextLayoutEngine(), booleanEngine: CGPathBooleanEngine())
        editor.select([id])
        return editor
    }

    private func patterned(_ kinds: [Effect.Kind], _ path: PathData = .rectangle(Rect(x: 60, y: 50, width: 280, height: 190)),
                           stroke: LineStyle? = LineStyle(width: 4)) -> Element {
        Element(content: .path(path, Style(fill: .pattern(PatternFill(pattern: Self.pattern)), stroke: stroke)),
                effects: EffectStack(kinds.map { Effect($0) }))
    }

    private func pixels(_ drawing: Drawing) throws -> [UInt8] {
        let image = try DrawingExporter(textEngine: CoreTextLayoutEngine()).image(drawing, scale: 1, background: .white)
        return [UInt8](try #require(image.dataProvider?.data) as Data)
    }

    /// The share of samples that differ by more than antialiasing does.
    private func difference(_ a: [UInt8], _ b: [UInt8]) -> Double {
        guard a.count == b.count else { return 1 }
        return Double(zip(a, b).count { abs(Int($0) - Int($1)) > 96 }) / Double(a.count)
    }

    /// What is left that is not a plain outline.
    private func leftovers(_ drawing: Drawing) -> (patterns: Int, masks: Int) {
        var result = (patterns: 0, masks: 0)
        for element in drawing.allElements {
            element.forEachDescendant {
                if $0.style?.patternIDs.isEmpty == false { result.patterns += 1 }
                if $0.style?.masked != nil { result.masks += 1 }
            }
        }
        return result
    }

    private func check(_ element: Element) throws {
        let editor = editor(element)
        let before = try pixels(editor.drawing)
        editor.applyEffects()
        let left = leftovers(editor.drawing)
        #expect(left.patterns == 0 && left.masks == 0)
        #expect(try difference(before, pixels(editor.drawing)) < 0.002)
        editor.undo()
        #expect(editor.drawing.allElements.first?.effects != nil)
    }

    @Test(arguments: effects) func patternsBecomeOutlines(_ kind: Effect.Kind) throws {
        try check(patterned([kind]))
    }

    @Test func finePatternsAreWrittenOutToo() throws {
        // Far more tiles than an effect bends one by one.
        for kind in [Effect.Kind.warp(Warp(.arc, bend: 0.4)), .roughen(size: 6, detail: 4, smooth: true, seed: 1)] {
            var element = patterned([kind])
            element.style?.fillTransform = FillTransform(start: .zero, end: .zero, transform: .scale(0.25, 0.25))
            try check(element)
        }
    }

    @Test func scatteredTilesStayWhereTheyWere() throws {
        var element = patterned([.puckerBloat(amount: 0.2)])
        element.style?.fill = .pattern(PatternFill(pattern: Self.pattern, gap: Vec2(4, 0), layout: .hex,
                                                   scatter: PatternScatter(turn: 0.5, resize: 0.3, seed: 4)))
        try check(element)
    }

    @Test func looksOfTheWholeAreKept() throws {
        var element = patterned([.roughen(size: 5, detail: 6, smooth: true, seed: 2)])
        element.opacity = 0.5
        element.shadow = DropShadow(color: InkColor(red: 0, green: 0, blue: 0, alpha: 0.5), radius: 4, offset: 8, angle: 0.8)
        try check(element)
    }

    @Test func holesStayOpen() throws {
        var element = patterned([.zigzag(amplitude: 3, ridges: 6, smooth: false)])
        guard let style = element.style else { return }
        element.content = .compoundPath([.rectangle(Rect(x: 60, y: 50, width: 280, height: 190)),
                                         .oval(in: Rect(x: 140, y: 90, width: 120, height: 110))], style)
        element.style?.fillRule = .evenOdd
        try check(element)
    }

    @Test func groupsAndTextFollow() throws {
        let plain = Element(content: .path(.rectangle(Rect(x: 60, y: 50, width: 120, height: 100)),
                                           Style(fill: .pattern(PatternFill(pattern: Self.pattern)))))
        let text = Element(content: .text(TextBox(text: "Abc", fontName: "Helvetica-Bold", fontSize: 90, width: 200,
                                                  transform: .translation(Vec2(180, 120))),
                                          Style(fill: .pattern(PatternFill(pattern: Self.pattern)))))
        for kind in [Effect.Kind.warp(Warp(.flag, bend: 0.4)), .roughen(size: 2, detail: 8, smooth: true, seed: 5)] {
            try check(Element(content: .group([plain, text]), effects: EffectStack([Effect(kind)])))
        }
    }

    @Test func strokesThatBendAndBrushesFollow() throws {
        var bending = patterned([.warp(Warp(.wave, bend: 0.4))], stroke: LineStyle(width: 8))
        bending.effects?.distortStroke = true
        try check(bending)
        var brush = LineStyle(width: 14)
        brush.brush = PathBrush(pattern: Self.pattern)
        try check(patterned([.twirl(angle: 0.4)], stroke: brush))
    }

    @Test func aMaskOfOnesOwnStaysAMask() throws {
        var element = patterned([.warp(Warp(.flag, bend: 0.4))])
        element.style?.masked = [Element(content: .path(.oval(in: Rect(x: 30, y: 30, width: 120, height: 120)),
                                                        Style(fill: .color(.red))))]
        let editor = editor(element)
        let before = try pixels(editor.drawing)
        editor.applyEffects()
        let left = leftovers(editor.drawing)
        #expect(left.patterns == 0 && left.masks == 1)
        #expect(try difference(before, pixels(editor.drawing)) < 0.002)
        var masked: [Element] = []
        for top in editor.drawing.allElements { top.forEachDescendant { masked += $0.style?.masked ?? [] } }
        #expect(masked.count == 1, "only what was masked before")
    }

    @Test func tilesWithGradientsAndTilesOfTheirOwn() throws {
        let inner = PatternID("test.inner")
        let gradient = InkGradient(kind: .linear, stops: [GradientStop(color: .red, ratio: 0), GradientStop(color: .black, ratio: 1)])
        var drawing = Drawing(size: Size2(400, 300))
        drawing.patterns[inner] = Self.tile
        drawing.patterns[Self.pattern] = PatternTile(name: "Nested", elements: [
            Element(id: ElementID(1), content: .path(.rectangle(Rect(x: 0, y: 0, width: 50, height: 70)), Style(fill: .gradient(gradient)))),
            Element(id: ElementID(2), content: .path(.oval(in: Rect(x: 50, y: 0, width: 50, height: 70)),
                                                     Style(fill: .pattern(PatternFill(pattern: inner))))),
            // Itself, which paints nothing.
            Element(id: ElementID(3), content: .path(.rectangle(Rect(x: 0, y: 70, width: 90, height: 10)),
                                                     Style(fill: .pattern(PatternFill(pattern: Self.pattern))))),
        ], size: Size2(100, 80))
        let id = drawing.append(patterned([.roughen(size: 4, detail: 6, smooth: true, seed: 2)]))
        let editor = Editor(drawing: drawing, textEngine: CoreTextLayoutEngine(), booleanEngine: CGPathBooleanEngine())
        editor.select([id])
        let before = try pixels(editor.drawing)
        editor.applyEffects()
        let left = leftovers(editor.drawing)
        #expect(left.patterns == 0 && left.masks == 0)
        #expect(try difference(before, pixels(editor.drawing)) < 0.002)
    }

    private func checkFlattening(_ element: Element) throws {
        let editor = editor(element)
        let before = try pixels(editor.drawing)
        #expect(editor.canPerform(.flatten))
        editor.perform(.flatten)
        let left = leftovers(editor.drawing)
        #expect(left.patterns == 0 && left.masks == 0)
        #expect(editor.drawing.allElements.count == 1 && editor.selection.elements.count == 1)
        #expect(try difference(before, pixels(editor.drawing)) < 0.002)
        editor.undo()
        #expect(editor.drawing.allElements.first?.style?.fill?.pattern != nil)
    }

    @Test func flatteningCutsTheTilesToo() throws {
        let oval = PathData.oval(in: Rect(x: 60, y: 50, width: 280, height: 190))
        try checkFlattening(patterned([], oval))
        try checkFlattening(patterned([], oval, stroke: nil))
        // The lines of a tile get thinner with it.
        var small = patterned([], oval)
        small.style?.fillTransform = FillTransform(start: .zero, end: .zero, transform: .scale(0.4, 0.4))
        try checkFlattening(small)
        var brush = LineStyle(width: 14)
        brush.brush = PathBrush(pattern: Self.pattern)
        try checkFlattening(patterned([], oval, stroke: brush))
    }

    @Test func flatteningWorksOnTextAndUnderEffects() throws {
        try checkFlattening(Element(content: .text(TextBox(text: "Abc", fontName: "Helvetica-Bold", fontSize: 120, width: 300,
                                                          transform: .translation(Vec2(60, 60))),
                                                  Style(fill: .pattern(PatternFill(pattern: Self.pattern))))))
        try checkFlattening(patterned([.warp(Warp(.flag, bend: 0.4))]))
        try checkFlattening(patterned([.roughen(size: 6, detail: 5, smooth: true, seed: 2)]))
    }
}
