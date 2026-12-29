import CoreGraphics
import Foundation
import InkCoreGraphics
import InkFiles
import InkModel
import Testing

private let fixtures = URL(filePath: #filePath)
    .appending(path: "../../../../../Fixtures/Goldens").standardizedFileURL

private func pixels(_ drawing: Drawing, scale: Double) throws -> [UInt8] {
    let image = try DrawingExporter().image(drawing, scale: scale, background: .white)
    var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
    bytes.withUnsafeMutableBytes { buffer in
        let context = CGContext(data: buffer.baseAddress, width: image.width, height: image.height,
                                bitsPerComponent: 8, bytesPerRow: image.width * 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    }
    return bytes
}

/// Export to SVG with the real text engine, read it back and compare pictures.
@Suite struct SVGFidelityTests {
    @Test(arguments: [
        "shapes", "compound", "dashes", "groups", "layers", "mask", "gradient_linear", "gradient_radial",
        "image", "shadows", "blendmodes", "text", "textpath", "arrowheads",
        "sample_boring", "sample_devilish", "sample_marker", "sample_mushroom_breakdown",
        "sample_space", "sample_toucan_in_the_shade",
    ])
    func exportedSVGLooksLikeTheDrawing(name: String) throws {
        let original = try DocumentFiles.read(Data(contentsOf: fixtures.appending(path: "\(name).inkpad")))
        let reopened = try DocumentFiles.read(DocumentFiles.svg(original))
        #expect(reopened.size == original.size)

        let scale = min(1, 600 / max(original.size.width, original.size.height))
        let before = try pixels(original, scale: scale)
        let after = try pixels(reopened, scale: scale)
        try #require(before.count == after.count)
        var total = 0
        for index in before.indices {
            total += abs(Int(before[index]) - Int(after[index]))
        }
        let difference = Double(total) / Double(before.count) / 255
        print("SVG \(name): \(String(format: "%.5f", difference))")
        #expect(difference < 0.01, "\(name)")
    }
}
