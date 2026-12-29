import InkEditing
import InkGeometry
import InkModel
import Testing

/// Every choice in the bars of the tools that have them.
@MainActor @Suite struct OptionTests {
    private func mirrored() -> Editor {
        let editor = makeEditor()
        editor.rectangle(40, 40, 40, 40)
        editor.tool = .mirror
        return editor
    }

    @Test(arguments: MirrorMode.allCases)
    func everyMirrorModeCanBeChosen(mode: MirrorMode) {
        let editor = mirrored()
        editor.setMirrorMode(mode == .mirror ? .rotate : .mirror)
        editor.setMirrorMode(mode)
        #expect(editor.replicaSession?.replicator.mirrorMode == mode)
    }

    @Test(arguments: PatternLayout.allCases)
    func everyPatternLayoutCanBeChosen(layout: PatternLayout) throws {
        let editor = makeEditor()
        editor.rectangle(40, 40, 40, 40)
        editor.makePattern()
        let id = try #require(editor.drawing.patterns.keys.first)
        editor.apply(.fill(.pattern(PatternFill(pattern: id))))
        editor.setPattern { $0.layout = layout }
        #expect(editor.elements[0].style?.fill?.pattern?.layout == layout)
    }

    @Test func smoothingDecidesHowManyPointsAStrokeKeeps() {
        func points(smoothing: Double) -> Int {
            let editor = makeEditor()
            editor.tool = .freehand
            editor.options.smoothing = smoothing
            let wobble = (1..<40).map { Vec2(20 + Double($0) * 8, 100 + ($0.isMultiple(of: 2) ? 6 : -6)) }
            editor.drag(Vec2(20, 100), Vec2(340, 100), via: wobble)
            return editor.elements.last?.path?.nodes.count ?? 0
        }
        #expect(points(smoothing: 20) < points(smoothing: 0.5))
    }

    /// What erasing does with it needs the platform's engine; the brush shows it.
    @Test(arguments: [4.0, 40.0])
    func theEraserSizeIsTheWidthOfItsBrush(size: Double) {
        let editor = makeEditor()
        editor.tool = .eraser
        editor.options.eraserSize = size
        editor.pointer(.began, PointerEvent(Vec2(80, 80)))
        editor.pointer(.moved, PointerEvent(Vec2(220, 80)))
        let widths = editor.overlay().compactMap { if case .brush(_, let width) = $0 { width } else { nil } }
        #expect(widths == [size])
    }
}
