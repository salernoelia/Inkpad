import CoreGraphics
import Foundation
import InkCanvas
import InkCoreGraphics
import InkGeometry
import InkModel
import Testing

/// Parts of a group that cannot reach a tile are left out of it, which must not
/// change a single pixel.
@Suite struct CullingTests {
    /// Objects strewn over 600 points: closed and open outlines, both fill
    /// rules, sharp miters, compound shapes, translucency and nested groups.
    private static func parts() -> [Element] {
        var seed: UInt64 = 7
        func next(_ limit: Double) -> Double {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Double(seed >> 40) / Double(1 << 24) * limit
        }
        let fill = Fill.color(InkColor(red: 0.2, green: 0.4, blue: 0.8, alpha: 0.7))
        let ink = InkColor(red: 0.8, green: 0.2, blue: 0.1, alpha: 0.6)
        var result: [Element] = []
        for index in 0..<160 {
            let origin = Vec2(next(600), next(600))
            let box = Rect(x: origin.x, y: origin.y, width: 3 + next(60), height: 3 + next(60))
            let path: PathData = switch index % 4 {
            case 0: .rectangle(box)
            case 1: .oval(in: box)
            case 2: PathData(points: [origin, origin + Vec2(70, 3), origin + Vec2(1, 9)], closed: true)
            default: PathData(points: [origin, origin + Vec2(next(50), next(50)), origin + Vec2(next(50), 0)])
            }
            let style = switch index % 3 {
            case 0: Style(fill: fill)
            case 1: Style(fill: fill, stroke: LineStyle(width: 7, cap: .square, join: .miter, color: ink))
            default: Style(stroke: LineStyle(width: 3, cap: .round, color: ink))
            }
            let content: Element.Content = index % 5 == 0
                ? .compoundPath([path, path.transformed(.translation(Vec2(9, 7)))],
                                Style(fill: style.fill ?? fill, stroke: style.stroke, fillRule: .evenOdd))
                : .path(path, style)
            var element = Element(id: ElementID(UInt64(index + 10)), content: content, opacity: index % 7 == 0 ? 0.5 : 1)
            if index % 11 == 0 { element = Element(id: ElementID(UInt64(index + 500)), content: .group([element]), opacity: 0.8) }
            result.append(element)
        }
        return result
    }

    @Test func leavingOutPartsChangesNoPixel() throws {
        let parts = Self.parts()
        let group = Element(id: ElementID(1), content: .group(parts), opacity: 0.9)
        let shaded = Element(id: ElementID(2), content: .group(parts), shadow: DropShadow(offset: 40))
        for element in [group, shaded] {
            var drawing = Drawing(size: Size2(1000, 1000))
            drawing.layers[0].elements = [element]
            let snapshot = RenderSnapshot(drawing: drawing, textEngine: CoreTextLayoutEngine(), cache: ImageCache())
            let geometry = ElementGeometry(drawing: drawing, textEngine: CoreTextLayoutEngine())
            for scale in [1.0, 3.7] {
                var plain = geometry
                plain.tolerance = ElementGeometry.tolerance(forScale: scale)
                let whole = DisplayListBuilder(geometry: plain).build([element])
                for origin in [Vec2(0, 0), Vec2(128, 256), Vec2(301.3, 77.7), Vec2(512, 512)] {
                    let area = Rect(x: origin.x, y: origin.y, width: 96, height: 96)
                    let culled = try #require(snapshot.image(of: area, scale: scale)?.dataProvider?.data)
                    let full = try #require(snapshot.image(of: area, scale: scale, list: whole)?.dataProvider?.data)
                    #expect(culled as Data == full as Data, "element \(element.id.raw), \(scale)x at \(origin)")
                }
            }
        }
    }

    @Test func partsOutOfSightAreLeftOut() {
        var drawing = Drawing(size: Size2(1000, 1000))
        drawing.layers[0].elements = [Element(id: ElementID(1), content: .group(Self.parts()))]
        let snapshot = RenderSnapshot(drawing: drawing, textEngine: CoreTextLayoutEngine(), cache: ImageCache())
        let area = Rect(x: 0, y: 0, width: 96, height: 96)
        let shown = snapshot.displayList(covering: area).ops.count
        let all = DisplayListBuilder(geometry: ElementGeometry(drawing: drawing, textEngine: CoreTextLayoutEngine()))
            .build(drawing.layers[0].elements).ops.count
        #expect(shown > 0 && shown < all / 3)
    }
}
