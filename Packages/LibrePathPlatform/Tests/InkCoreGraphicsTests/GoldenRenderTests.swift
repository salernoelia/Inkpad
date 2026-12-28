import CoreGraphics
import Foundation
import ImageIO
import InkCoreGraphics
import InkGeometry
import InkLegacyImport
import InkModel
import Testing
import UniformTypeIdentifiers

let goldens = URL(filePath: #filePath)
    .appending(path: "../../../../../Fixtures/Goldens").standardizedFileURL

private func names() -> [String] {
    ((try? FileManager.default.contentsOfDirectory(atPath: goldens.path())) ?? [])
        .filter { $0.hasSuffix(".inkpad") }.map { String($0.dropLast(7)) }.sorted()
}

private struct Pixels {
    var width: Int
    var height: Int
    var bytes: [UInt8]

    init(_ image: CGImage) {
        let width = image.width, height = image.height
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        bytes.withUnsafeMutableBytes { buffer in
            let ctx = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                bytesPerRow: width * 4, space: DisplayListRenderer.colorSpace,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        self.width = width
        self.height = height
        self.bytes = bytes
    }

    /// Mean absolute channel difference over the whole image and the worst
    /// 64 px block, both from 0 to 1.
    func difference(from other: Pixels) -> (mean: Double, worstBlock: Double) {
        let block = 64
        let columns = (width + block - 1) / block
        let rows = (height + block - 1) / block
        var sums = [Double](repeating: 0, count: columns * rows)
        var counts = [Double](repeating: 0, count: columns * rows)
        var total = 0.0
        for y in 0..<height {
            for x in 0..<width {
                let i = (y * width + x) * 4
                var d = 0
                for c in 0..<3 { d += abs(Int(bytes[i + c]) - Int(other.bytes[i + c])) }
                let value = Double(d) / (3 * 255)
                total += value
                sums[(y / block) * columns + x / block] += value
                counts[(y / block) * columns + x / block] += 1
            }
        }
        let worst = zip(sums, counts).map { $0 / max(1, $1) }.max() ?? 0
        return (total / Double(width * height), worst)
    }
}

private func load(_ url: URL) -> CGImage? {
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
    return CGImageSourceCreateImageAtIndex(source, 0, nil)
}

@Suite struct GoldenRenderTests {
    /// Every document saved by the legacy app must look the same here.
    @Test(arguments: names())
    func matchesLegacyRendering(name: String) throws {
        let drawing = try LegacyImporter.read(Data(contentsOf: goldens.appending(path: "\(name).inkpad"))).drawing
        let expected = try #require(load(goldens.appending(path: "\(name).png")))
        let scale = min(2, 1200 / max(drawing.size.width, drawing.size.height))
        let actual = try DrawingExporter().image(drawing, scale: scale, background: .white)
        try #require(abs(actual.width - expected.width) <= 1 && abs(actual.height - expected.height) <= 1)

        let a = Pixels(actual), b = Pixels(expected)
        try #require(a.width == b.width && a.height == b.height)
        let difference = a.difference(from: b)

        // Set LIBREPATH_RENDER_OUT to inspect failures.
        if let out = ProcessInfo.processInfo.environment["LIBREPATH_RENDER_OUT"] {
            try DrawingExporter.encode(actual, type: .png).write(to: URL(filePath: out).appending(path: "\(name).png"))
            print("golden \(name) mean \(difference.mean) worst \(difference.worstBlock)")
        }
        #expect(difference.mean < 0.01, "\(name) mean difference \(difference.mean)")
        #expect(difference.worstBlock < 0.05, "\(name) worst block \(difference.worstBlock)")
    }
}
