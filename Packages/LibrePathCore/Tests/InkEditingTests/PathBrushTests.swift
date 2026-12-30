import Foundation
import InkGeometry
import Testing
@testable import InkEditing
@testable import InkModel

@MainActor @Suite struct PathBrushTests {
    private let id = PatternID("arrow")
    /// 20 long and 10 high, a wedge pointing along the path.
    private let tile = PatternTile(name: "Arrow", elements: [
        Element(id: ElementID(1), content: .path(PathData(points: [Vec2(0, 0), Vec2(20, 5), Vec2(0, 10)], closed: true),
                                                 Style(fill: .color(.black)))),
    ], size: Size2(20, 10))

    private func geometry(_ tile: PatternTile? = nil) -> ElementGeometry {
        var geometry = ElementGeometry(images: [:], textEngine: PlaceholderTextLayoutEngine())
        geometry.patterns = [id: tile ?? self.tile]
        return geometry
    }

    private func line(_ path: PathData, width: Double = 10, profile: WidthProfile? = nil,
                      _ change: (inout PathBrush) -> Void = { _ in }) -> Element {
        var brush = PathBrush(pattern: id)
        change(&brush)
        return Element(id: ElementID(7), content: .path(path, Style(stroke: LineStyle(width: width, profile: profile, brush: brush))))
    }

    @Test func tilesFillAStraightLineExactly() throws {
        for bends in [true, false] {
            let stroke = try #require(geometry().brushed(line(.line(from: Vec2(0, 50), to: Vec2(200, 50))) { $0.bends = bends }))
            #expect(stroke.total == 10 && stroke.shown == 10)
            for (i, element) in stroke.elements.enumerated() {
                let box = try #require(element.contours[0].bounds)
                #expect(abs(box.minX - Double(i) * 20) < 1e-3 && abs(box.width - 20) < 1e-3)
                #expect(abs(box.minY - 45) < 1e-3 && abs(box.height - 10) < 1e-3)
                // Points the way the path runs, with its top up.
                #expect(abs(element.contours[0].nodes[1].anchor.x - Double(i + 1) * 20) < 1e-3)
                #expect(element.contours[0].nodes[0].anchor.y < 50)
            }
        }
    }

    @Test func onlyWholeTilesAreUsed() throws {
        let path = PathData.line(from: .zero, to: Vec2(208, 0))
        let bent = try #require(geometry().brushed(line(path)))
        #expect(bent.total == 10)
        #expect(abs(bent.elements[9].contours[0].bounds!.maxX - 208) < 1e-3)
        // Stamps keep their shape and share out the rest.
        let stamped = try #require(geometry().brushed(line(path) { $0.bends = false }))
        #expect(stamped.elements.allSatisfy { abs($0.contours[0].bounds!.width - 20) < 1e-6 })
        #expect(geometry().brushed(line(path) { $0.spacing = 1 })?.total == 5)
    }

    @Test func bentTilesFollowACircle() throws {
        let circle = PathData.oval(in: Rect(x: 0, y: 0, width: 200, height: 200))
        let stroke = try #require(geometry().brushed(line(circle) { $0.bends = true }))
        #expect(stroke.total == 31)
        for element in stroke.elements {
            for point in element.contours[0].flattened(tolerance: 0.1) {
                let distance = point.distance(to: Vec2(100, 100))
                #expect(distance > 94.5 && distance < 105.5)
            }
        }
    }

    @Test func tilesStopAtCorners() throws {
        let square = PathData.rectangle(Rect(x: 0, y: 0, width: 100, height: 100))
        let stroke = try #require(geometry().brushed(line(square)))
        #expect(stroke.total == 20)
        // No tile reaches around a corner, so all are as high as the line is wide.
        for element in stroke.elements {
            let box = element.contours[0].bounds!
            #expect(abs(min(box.width, box.height) - 10) < 1e-3)
        }
        let around = try #require(geometry().brushed(line(PathData.rectangle(Rect(x: 0, y: 0, width: 95, height: 95))) { $0.stopsAtCorners = false }))
        #expect(around.total == 19)
    }

    @Test func aProfileChangesTheHeight() throws {
        let stroke = try #require(geometry().brushed(line(.line(from: .zero, to: Vec2(200, 0)), profile: WidthPreset.taperEnd.profile)))
        let heights = stroke.elements.map { $0.contours[0].bounds!.height }
        #expect(heights.first! > 9)
        #expect(zip(heights, heights.dropFirst()).allSatisfy { $0 > $1 })
    }

    @Test func unbentTilesFollowTheirSize() throws {
        let profile = WidthProfile([.init(0, 1), .init(0.5, 3), .init(1, 1)])
        let element = line(.line(from: .zero, to: Vec2(600, 0)), profile: profile) { $0.bends = false }
        let stroke = try #require(geometry().brushed(element))
        let boxes = stroke.elements.map { $0.contours[0].bounds! }
        for (a, b) in zip(boxes, boxes.dropFirst()) {
            // Side by side, with neither a gap nor an overlap to speak of.
            #expect(abs(b.minX - a.maxX) < 0.12 * max(a.width, b.width))
        }
        for i in 0..<stroke.first {
            let distance = stroke.distance(ofTile: Double(i) + 0.5)
            #expect(abs(distance - boxes[i].midX) < 0.01)
            #expect(abs(stroke.tile(at: distance)! - Double(i) - 0.5) < 1e-6)
        }
        // A line that thins out to nothing still has an end.
        #expect(geometry().brushed(line(.line(from: .zero, to: Vec2(600, 0)), profile: WidthPreset.taperEnd.profile) { $0.bends = false })!.total < 200)
    }

    @Test func thereIsALimit() throws {
        let stroke = try #require(geometry().brushed(line(.line(from: .zero, to: Vec2(20_000, 0)))))
        #expect(stroke.shown == PathBrush.limit && stroke.total == 1000)
    }

    @Test func aMirroredLineShowsMirroredTiles() throws {
        let path = PathData.line(from: .zero, to: Vec2(100, 0))
        let lopsided = PatternTile(name: "Up", elements: [
            Element(content: .path(.rectangle(Rect(x: 0, y: 0, width: 20, height: 3)), Style(fill: .color(.black)))),
        ], size: Size2(20, 10))
        for bends in [true, false] {
            let element = line(path) { $0.bends = bends }
            let up = try #require(geometry(lopsided).brushed(element)).elements[0].contours[0].bounds!
            let down = try #require(geometry(lopsided).brushed(element.transformed(.scale(1, -1)))).elements[0].contours[0].bounds!
            #expect(up.maxY < 0 && down.minY > 0)
        }
    }

    @Test func aTileBrushedWithItselfComesToAnEnd() {
        var own = tile
        own.elements.append(line(.line(from: .zero, to: Vec2(20, 0))))
        let builder = DisplayListBuilder(geometry: geometry(own))
        #expect(!builder.build([line(.line(from: .zero, to: Vec2(100, 0)))]).ops.isEmpty)
    }

    @Test func boundsHoldEveryTile() throws {
        let element = line(.line(from: .zero, to: Vec2(100, 0)), width: 30)
        let box = try #require(geometry().styleBounds(of: element))
        #expect(abs(box.minY + 15) < 0.01 && abs(box.maxY - 15) < 0.01)
    }

    // MARK: Editing

    private func editor() -> (Editor, ElementID) {
        let editor = makeEditor()
        let id = editor.drawing.append(Element(content: .path(.line(from: Vec2(100, 100), to: Vec2(300, 100)),
                                                              Style(stroke: LineStyle(width: 1)))))
        editor.select([id])
        editor.apply(.strokeBrush(PathBrush(pattern: PatternID("preset.dots"))))
        return (editor, id)
    }

    @Test func aBrushBringsItsTileAndAWidthToSeeItBy() {
        let (editor, id) = editor()
        #expect(editor.drawing.patterns[PatternID("preset.dots")] != nil)
        #expect(editor.drawing.find(id)?.style?.stroke?.width == 20)
        #expect(editor.brushCount?.total == 10)
        editor.apply(.strokeWidth(40))
        #expect(editor.brushCount?.total == 5)
        #expect(editor.patterns(usedBy: editor.elements).count == 1)
    }

    @Test func draggingTheGripMovesTheTiles() throws {
        let (editor, id) = editor()
        let grip = try #require(editor.brushGrip())
        #expect(grip.point.distance(to: Vec2(170, 100)) < 0.01)
        editor.drag(Vec2(170, 100), Vec2(175, 100))
        #expect(abs(editor.drawing.find(id)!.style!.stroke!.brush!.offset - 0.25) < 0.01)
        editor.undo()
        #expect(editor.drawing.find(id)?.style?.stroke?.brush?.offset == 0)
    }

    @Test func outliningAndFlatteningLeaveObjects() {
        for command in [Command.outlineStroke, .flatten] {
            let (editor, _) = editor()
            #expect(editor.canPerform(command))
            editor.perform(command)
            #expect(editor.elements.count == 1)
            #expect(editor.elements[0].children?.count == 10)
        }
    }

    @Test func shapesBuiltFromBrushedOnesKeepTheBrush() throws {
        let editor = makeEditor()
        let style = Style(stroke: LineStyle(width: 10, brush: PathBrush(pattern: PatternID("preset.dots"))))
        let ids = [Rect(x: 50, y: 50, width: 100, height: 100), Rect(x: 100, y: 100, width: 100, height: 100)].map {
            editor.drawing.append(Element(content: .path(.rectangle($0), style)))
        }
        editor.select(Set(ids))
        editor.tool = .shapeBuilder
        editor.drag(Vec2(75, 75), Vec2(125, 125))
        editor.finishShapeBuilder(apply: true)
        #expect(!editor.elements.isEmpty)
        #expect(editor.elements.allSatisfy { $0.style?.stroke?.brush != nil })
    }

    @Test func deletingThePatternLeavesALine() {
        let (editor, id) = editor()
        editor.deletePattern(PatternID("preset.dots"))
        #expect(editor.drawing.find(id)?.style?.stroke != nil)
        #expect(editor.drawing.find(id)?.style?.stroke?.brush == nil)
    }
}
