import CoreGraphics
import Foundation
import InkCanvas
import InkCoreGraphics
import InkFiles
import InkGeometry
import InkModel
import Testing

private let fixtures = URL(filePath: #filePath)
    .appending(path: "../../../../../Fixtures/Goldens").standardizedFileURL

private func draw(_ image: CGImage, into context: CGContext, at origin: CGPoint, height: Int) {
    context.draw(image, in: CGRect(x: origin.x, y: Double(height) - origin.y - Double(image.height),
                                   width: Double(image.width), height: Double(image.height)))
}

private func bytes(_ width: Int, _ height: Int, _ body: (CGContext) -> Void) -> [UInt8] {
    var bytes = [UInt8](repeating: 0, count: width * height * 4)
    bytes.withUnsafeMutableBytes { buffer in
        body(CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                       bytesPerRow: width * 4, space: DisplayListRenderer.colorSpace,
                       bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!)
    }
    return bytes
}

/// Tiles are drawn separately, each with only the objects that reach it. Put
/// side by side they must look like the page drawn in one go, shadows and
/// all, or lines show where they meet.
@Suite struct TileSeamTests {
    @Test(arguments: ["shadows", "mask", "gradient_radial", "text", "sample_toucan_in_the_shade", "sample_space"])
    func tilesAddUpToTheWholePicture(name: String) throws {
        let drawing = try DocumentFiles.read(Data(contentsOf: fixtures.appending(path: "\(name).inkpad")))
        let snapshot = RenderSnapshot(drawing: drawing, textEngine: CoreTextLayoutEngine(), cache: ImageCache())
        let scale = 1.0
        let span = 128.0
        let columns = Int((drawing.size.width / span).rounded(.up))
        let rows = Int((drawing.size.height / span).rounded(.up))
        let width = columns * Int(span), height = rows * Int(span)

        let whole = try #require(snapshot.image(of: Rect(x: 0, y: 0, width: Double(width), height: Double(height)),
                                                scale: scale))
        let expected = bytes(width, height) { draw(whole, into: $0, at: .zero, height: height) }
        var failed = false
        let stitched = bytes(width, height) { context in
            for column in 0..<columns {
                for row in 0..<rows {
                    let area = Rect(x: Double(column) * span, y: Double(row) * span, width: span, height: span)
                    guard let tile = snapshot.image(of: area, scale: scale) else {
                        failed = true
                        continue
                    }
                    draw(tile, into: context, at: CGPoint(x: area.minX, y: area.minY), height: height)
                }
            }
        }
        #expect(!failed)

        var visiblyDifferent = 0
        for index in expected.indices where abs(Int(expected[index]) - Int(stitched[index])) > 12 {
            visiblyDifferent += 1
        }
        let share = Double(visiblyDifferent) / Double(expected.count)
        #expect(share < 0.001, "\(name): \(share)")
    }
}
