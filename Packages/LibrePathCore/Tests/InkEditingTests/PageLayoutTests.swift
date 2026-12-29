import InkGeometry
import Testing
@testable import InkEditing
@testable import InkModel

/// Guides set out over the page, and artwork that grows with it.
@MainActor @Suite struct PageLayoutTests {
    private func positions(_ layout: GuideLayout, _ axis: RulerGuide.Axis, on size: Size2 = Size2(400, 300)) -> [Double] {
        layout.guides(on: size).filter { $0.axis == axis }.map(\.position)
    }

    @Test func marginsRunAlongEveryBorder() {
        #expect(positions(GuideLayout(margin: 20), .vertical) == [20, 380])
        #expect(positions(GuideLayout(margin: 20), .horizontal) == [20, 280])
        #expect(GuideLayout().guides(on: Size2(400, 300)).isEmpty)
    }

    @Test func columnsShareWhatTheMarginsLeave() {
        #expect(positions(GuideLayout(margin: 20, columns: 3), .vertical) == [20, 140, 260, 380])
        #expect(positions(GuideLayout(margin: 20, columns: 2, gutter: 20), .vertical) == [20, 190, 210, 380])
        // A line in the middle and one between two columns are the same one.
        #expect(positions(GuideLayout(columns: 2, centered: true), .vertical) == [200])
        #expect(positions(GuideLayout(rows: 3), .horizontal) == [100, 200])
    }

    @Test func tooMuchIsHeldBack() {
        for axis in [RulerGuide.Axis.vertical, .horizontal] {
            let lines = positions(GuideLayout(margin: 1000, columns: 12, rows: 12, gutter: 1000), axis)
            #expect(lines == lines.sorted() && lines.first! > 0 && lines.last! < 400 && Set(lines).count == lines.count)
        }
    }

    @Test func aLayoutIsOneStepAndLeavesOtherGuides() throws {
        let editor = makeEditor { $0.settings.guides = [RulerGuide(.vertical, at: 33)] }
        editor.beginGuideLayout()
        var layout = try #require(editor.guideLayout)
        #expect(layout.margin == 20)
        editor.finishGuideLayout(apply: false)
        #expect(editor.guideLayout == nil && !editor.canUndo)
        editor.beginGuideLayout()
        editor.finishGuideLayout()
        #expect(editor.drawing.settings.guides?.count == 5)
        // The same again adds nothing.
        editor.beginGuideLayout()
        editor.finishGuideLayout()
        #expect(editor.drawing.settings.guides?.count == 5)
        layout.replaces = true
        editor.beginGuideLayout()
        editor.setGuideLayout(layout)
        editor.finishGuideLayout()
        #expect(editor.drawing.settings.guides?.count == 4)
        editor.undo()
        editor.undo()
        #expect(editor.drawing.settings.guides == [RulerGuide(.vertical, at: 33)])
    }

    @Test func artworkGrowsWithThePage() {
        let editor = makeEditor { $0.settings.guides = [RulerGuide(.vertical, at: 100)] }
        var box = Element(content: .path(.rectangle(Rect(x: 50, y: 50, width: 100, height: 100)),
                                         Style(stroke: LineStyle(width: 4, dash: [2, 3]))))
        box.shadow = DropShadow(radius: 5, offset: 3)
        let id = editor.drawing.append(Element(content: .group([box])))
        editor.setSize(Size2(800, 800), scalingArtwork: true)
        let grown = editor.drawing.find(id)!.children![0]
        #expect(editor.bounds(id) == Rect(x: 100, y: 100, width: 200, height: 200))
        #expect(grown.style?.stroke?.width == 8 && grown.style?.stroke?.dash == [4, 6])
        #expect(grown.shadow?.offset == 6 && grown.shadow?.radius == 10)
        #expect(editor.drawing.settings.guides == [RulerGuide(.vertical, at: 200)] && editor.drawing.settings.gridSpacing == 72)
        // Of other proportions it is fitted in the middle.
        editor.setSize(Size2(1000, 400), scalingArtwork: true)
        #expect(editor.bounds(id) == Rect(x: 350, y: 50, width: 100, height: 100))
        editor.undo()
        editor.undo()
        #expect(editor.bounds(id).minX == 50 && editor.drawing.size == Size2(400, 400))
        editor.setSize(Size2(800, 800))
        #expect(editor.bounds(id).minX == 50)
    }
}
