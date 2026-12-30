import CoreGraphics
@testable import InkCanvas
import InkEditing
import InkGeometry
import InkModel
import QuartzCore
import Testing

/// Object outlines are placed by moving their layer, which must look like
/// drawing them where they are.
@MainActor @Suite struct OverlayLinesTests {
    private let contours = [
        PathData.oval(in: Rect(x: 20, y: 20, width: 90, height: 60)),
        PathData(points: [Vec2(40, 100), Vec2(130, 30), Vec2(120, 120)], closed: true),
    ]
    private let color = InkColor(red: 0, green: 0, blue: 0)

    private func pixels(_ renderer: OverlayRenderer) -> [UInt8] {
        let side = 400
        var data = [UInt8](repeating: 0, count: side * side * 4)
        data.withUnsafeMutableBytes { buffer in
            let context = CGContext(data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8,
                                    bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(),
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            renderer.root.render(in: context)
        }
        return data
    }

    @Test(arguments: [
        Transform.identity, .translation(31.5, -7), .rotation(0.4, around: Vec2(70, 70)),
        .scale(1.6, 1.6, around: Vec2(20, 20)), .scale(2.2, 0.6, around: Vec2(20, 20)),
    ])
    func movedLinesLookLikeLinesDrawnThere(transform: Transform) {
        var viewport = Viewport()
        viewport.size = Size2(400, 400)
        viewport.zoom(by: 2 / viewport.scale, around: .zero)

        let placed = OverlayRenderer()
        placed.draw([.outlines(contours, color, transform)], viewport: viewport)
        let drawn = OverlayRenderer()
        drawn.draw(contours.map { .outline($0.transformed(transform), color) }, viewport: viewport)

        let a = pixels(placed)
        let b = pixels(drawn)
        #expect(a.contains { $0 > 0 })
        // Only the soft edges of a line may differ, and only slightly.
        #expect(zip(a, b).count { abs(Int($0) - Int($1)) > 24 } == 0)
    }

    @Test func panningKeepsTheBuiltPath() {
        var viewport = Viewport()
        viewport.size = Size2(400, 400)
        let renderer = OverlayRenderer()
        renderer.draw([.outlines(contours, color, nil)], viewport: viewport)
        let layer = renderer.root.sublayers?.first as? CAShapeLayer
        let path = layer?.path
        viewport.offset += Vec2(10, 0)
        renderer.draw([.outlines(contours, color, nil)], viewport: viewport)
        #expect(path != nil && layer?.path === path)

        // Changed contours are built anew.
        renderer.draw([.outlines([contours[0]], color, nil)], viewport: viewport)
        #expect(layer?.path !== path)
    }
}
