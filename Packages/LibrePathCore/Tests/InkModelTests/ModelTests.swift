import Foundation
import InkGeometry
import Testing
@testable import InkModel

private func rectElement(_ x: Double, _ y: Double, _ w: Double, _ h: Double, style: Style = Style(fill: .color(.red))) -> Element {
    Element(content: .path(.rectangle(Rect(x: x, y: y, width: w, height: h)), style))
}

private let geometry = ElementGeometry(images: [:], textEngine: PlaceholderTextLayoutEngine())

@Suite struct ColorTests {
    @Test func rgbRoundTrip() {
        for r in stride(from: 0.0, through: 1.0, by: 0.25) {
            for g in stride(from: 0.0, through: 1.0, by: 0.25) {
                for b in stride(from: 0.0, through: 1.0, by: 0.25) {
                    let c = InkColor(red: r, green: g, blue: b).rgb
                    #expect(abs(c.red - r) < 1e-9 && abs(c.green - g) < 1e-9 && abs(c.blue - b) < 1e-9)
                }
            }
        }
    }

    @Test func adjustments() {
        #expect(InkColor.red.hexString == "#ff0000")
        #expect(InkColor.red.inverted.hexString == "#00ffff")
        #expect(InkColor.red.desaturated.hexString == "#ffffff")
        #expect(InkColor.red.adjusting(hue: -1.0 / 3, saturation: 0, brightness: 0).hexString == "#0000ff")
        #expect(InkColor.black.blended(with: .white, fraction: 0.5).hexString == "#808080")
    }

    @Test func gradientSampling() {
        let g = InkGradient(stops: [GradientStop(color: .white, ratio: 1), GradientStop(color: .black, ratio: 0)])
        #expect(g.stops.first?.color == .black)
        #expect(g.color(at: 0.5).hexString == "#808080")
        #expect(g.addingStop(at: 0.25).stops.count == 3)
        #expect(g.removingStop(at: 0).stops.count == 2, "never fewer than two stops")
        #expect(g.reversed().stops.first?.color == .white)
    }
}

@Suite struct DrawingTests {
    @Test func identifiersAreUniqueThroughoutNesting() {
        var drawing = Drawing(size: Size2(100, 100))
        let group = Element(content: .group([rectElement(0, 0, 1, 1), rectElement(1, 1, 1, 1)]))
        drawing.append(group)
        drawing.append(group)
        var ids: [ElementID] = []
        for element in drawing.allElements { element.forEachDescendant { ids.append($0.id) } }
        #expect(ids.count == 6)
        #expect(Set(ids).count == 6)
    }

    @Test func layerNamesDoNotRepeat() {
        var drawing = Drawing(size: Size2(10, 10))
        drawing.layers.append(InkLayer(id: drawing.makeLayerID(), name: "Layer 3"))
        #expect(drawing.uniqueLayerName() == "Layer 4")
    }

    @Test func imagesAreStoredOnceAndPurged() {
        var drawing = Drawing(size: Size2(10, 10))
        let asset = ImageAsset(data: Data([1, 2, 3]), pixelSize: Size2(4, 4), mimeType: "image/png")
        let a = drawing.addImage(asset)
        let b = drawing.addImage(asset)
        #expect(a == b && drawing.images.count == 1)
        #expect(a.sha256 == "039058c6f2c0cb492c533b0a4d14ef77cc0f78abccced5287d84a1a2011cfb81")
        let id = drawing.append(Element(content: .image(a, .identity)))
        drawing.purgeUnusedImages()
        #expect(drawing.images.count == 1)
        drawing.removeElements([id])
        drawing.purgeUnusedImages()
        #expect(drawing.images.isEmpty)
    }

    @Test func emptyLayerListGetsALayer() {
        let drawing = Drawing(size: Size2(10, 10), settings: DrawingSettings(), layers: [], activeLayerIndex: 5, images: [:])
        #expect(drawing.layers.count == 1)
        #expect(drawing.activeLayerID == drawing.layers[0].id)
    }
}

@Suite struct ElementTests {
    @Test func transformMovesGradientAndMaskButNotStrokeWidth() throws {
        var style = Style(fill: .gradient(.default), stroke: LineStyle(width: 4))
        style.fillTransform = FillTransform(start: .zero, end: Vec2(10, 0))
        style.masked = [rectElement(1, 1, 2, 2)]
        let moved = Element(content: .path(.rectangle(Rect(x: 0, y: 0, width: 10, height: 10)), style))
            .transformed(.scale(2, 2))
        let result = try #require(moved.style)
        #expect(result.stroke?.width == 4)
        #expect(result.fillTransform?.transformedEnd == Vec2(20, 0))
        #expect(geometry.bounds(of: result.masked![0]) == Rect(x: 2, y: 2, width: 4, height: 4))
    }

    @Test func styleBoundsCoverStrokeAndShadow() throws {
        var element = rectElement(10, 10, 20, 20, style: Style(stroke: LineStyle(width: 4, join: .miter)))
        let stroked = try #require(geometry.styleBounds(of: element))
        #expect(stroked.contains(Rect(x: 8, y: 8, width: 24, height: 24)))
        element.shadow = DropShadow(radius: 5, offset: 10, angle: 0)
        let shadowed = try #require(geometry.styleBounds(of: element))
        #expect(shadowed.maxX >= stroked.maxX + 15 - 1e-9)
        #expect(abs(shadowed.minX - stroked.minX) < 1e-9)
    }

    @Test func groupBoundsAreTheUnion() {
        let group = Element(content: .group([rectElement(0, 0, 10, 10), rectElement(20, 30, 10, 10)]))
        #expect(geometry.bounds(of: group) == Rect(x: 0, y: 0, width: 30, height: 40))
    }

    @Test func colorAdjustmentReachesNestedElements() {
        let group = Element(content: .group([rectElement(0, 0, 1, 1)]), shadow: DropShadow(color: .red))
        let result = group.adjustingColors(scope: .all) { $0.inverted }
        #expect(result.shadow?.color.hexString == "#00ffff")
        #expect(result.children?.first?.style?.fill?.color?.hexString == "#00ffff")
    }
}

@Suite struct ArrowheadTests {
    @Test func everyArrowheadStartsAtTheOrigin() {
        for kind in ArrowheadKind.allCases {
            let bounds = Rect.union(kind.geometry.outline.map(\.bounds))!
            #expect(abs(bounds.minX) < 1e-9 && abs(bounds.minY) < 1e-9, "\(kind)")
        }
    }

    @Test func strokeIsShortenedForArrows() {
        let line = PathData.line(from: .zero, to: Vec2(100, 0))
        let style = LineStyle(width: 2, startArrow: .arrow2, endArrow: .arrow2)
        let result = line.arrowedStroke(style)
        #expect(result.arrows.count == 2)
        #expect(result.path.nodes.first!.anchor.x > 5)
        #expect(result.path.nodes.last!.anchor.x < 95)
        // The arrow tips still reach the original end points.
        let tips = Rect.union(result.arrows.map(\.bounds))!
        #expect(abs(tips.minX) < 0.01 && abs(tips.maxX - 100) < 0.01)
    }

    @Test func arrowsThatDoNotFitAreBothDropped() {
        let line = PathData.line(from: .zero, to: Vec2(10, 0))
        let result = line.arrowedStroke(LineStyle(width: 4, endArrow: .arrow1))
        #expect(result.arrows.isEmpty)
        #expect(result.path == line)
    }

    @Test func dashNormalisation() {
        #expect(LineStyle(dash: [4, 0, 0]).effectiveDash == [4, 4])
        #expect(LineStyle(dash: [0, 0]).effectiveDash == [])
        #expect(LineStyle(cap: .butt, dash: [0, 5]).effectiveDash == [0.1, 5])
        #expect(LineStyle(cap: .round, dash: [0, 5]).effectiveDash == [0, 5])
    }
}

@Suite struct DisplayListTests {
    let builder = DisplayListBuilder(geometry: geometry)

    @Test func simpleFillWithOpacityDoesNotNeedIsolation() {
        var element = rectElement(0, 0, 1, 1)
        element.opacity = 0.5
        let ops = builder.build([element]).ops
        #expect(ops.count == 3)
        #expect(ops[0] == .pushGroup(opacity: 0.5, blend: .normal, shadow: nil, isolated: false))
    }

    @Test func fillPlusStrokeWithOpacityIsIsolated() {
        var element = rectElement(0, 0, 1, 1, style: Style(fill: .color(.red), stroke: LineStyle(width: 2)))
        element.opacity = 0.5
        #expect(builder.build([element]).ops.first == .pushGroup(opacity: 0.5, blend: .normal, shadow: nil, isolated: true))
    }

    @Test func maskClipsItsContents() {
        var style = Style()
        style.masked = [rectElement(0, 0, 1, 1)]
        let ops = builder.build([rectElement(0, 0, 5, 5, style: style)]).ops
        #expect(ops.count == 3)
        if case .pushClip = ops[0] {} else { Issue.record("expected clip first") }
        #expect(ops[2] == .popClip)
    }

    @Test func hiddenLayersExcludedElementsAndOffscreenElementsAreSkipped() {
        var drawing = Drawing(size: Size2(100, 100))
        let visible = drawing.append(rectElement(0, 0, 10, 10))
        drawing.append(rectElement(80, 80, 10, 10))
        #expect(builder.build(drawing, clip: Rect(x: 0, y: 0, width: 20, height: 20)).ops.count == 1)
        #expect(builder.build(drawing, excluding: [visible]).ops.count == 1)
        drawing.layers[0].visible = false
        #expect(builder.build(drawing).ops.isEmpty)
    }

    @Test func unpaintedShapesEmitNothing() {
        #expect(builder.build([rectElement(0, 0, 1, 1, style: Style())]).ops.isEmpty)
    }
}
