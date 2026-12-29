import CoreGraphics
import Foundation
import InkCoreGraphics
import InkFiles
import InkGeometry
import InkModel
import Testing

private let fixtures = URL(filePath: #filePath)
    .appending(path: "../../../../../Fixtures/Goldens").standardizedFileURL

private func sample() -> Drawing {
    var drawing = Drawing(size: Size2(200, 100))
    drawing.append(Element(content: .path(.rectangle(Rect(x: 10, y: 10, width: 80, height: 40)), Style(fill: .color(.red)))))
    return drawing
}

@Suite struct DocumentFilesTests {
    @Test func savedDocumentsOpenAgain() throws {
        let data = try DocumentFiles.write(sample())
        #expect(DocumentFiles.kind(of: data) == .librePath)
        let drawing = try DocumentFiles.read(data)
        #expect(drawing.size == Size2(200, 100))
        #expect(drawing.layers.flatMap(\.elements).count == 1)
    }

    @Test func svgOpensPlainAndCompressed() throws {
        for compressed in [false, true] {
            let data = try DocumentFiles.svg(sample(), compressed: compressed)
            #expect(DocumentFiles.kind(of: data) == .svg)
            let drawing = try DocumentFiles.read(data)
            #expect(drawing.layers.flatMap(\.elements).count == 1)
        }
    }

    @Test func legacyDocumentsOpen() throws {
        let data = try Data(contentsOf: fixtures.appending(path: "shapes.inkpad"))
        #expect(DocumentFiles.kind(of: data) == .legacyInkpad)
        let drawing = try DocumentFiles.read(data)
        #expect(!drawing.layers.flatMap(\.elements).isEmpty)
    }

    /// The whole migration path: old document, new format, back again, same picture.
    @Test(arguments: ["shapes", "gradient_linear", "layers", "mask", "text", "image", "sample_toucan_in_the_shade"])
    func migrationKeepsTheDrawing(name: String) throws {
        let data = try Data(contentsOf: fixtures.appending(path: "\(name).inkpad"))
        let original = try DocumentFiles.read(data)
        let reopened = try DocumentFiles.read(DocumentFiles.write(original))
        #expect(reopened.size == original.size)
        #expect(reopened.layers.map(\.name) == original.layers.map(\.name))
        let exporter = DrawingExporter()
        let before = try exporter.png(original, scale: 0.5, background: .white)
        let after = try exporter.png(reopened, scale: 0.5, background: .white)
        #expect(before == after)
    }

    @Test func thumbnailsComeFromAnyFormat() throws {
        for data in [try DocumentFiles.write(sample()), try DocumentFiles.svg(sample())] {
            let image = try DocumentFiles.thumbnail(of: data, maxDimension: 128)
            #expect(max(image.width, image.height) >= 128)
        }
    }

    /// Rendering afresh costs memory that thumbnail extensions do not have.
    @Test func aStoredPictureIsNotRenderedAgainForALargerRequest() throws {
        let data = try DocumentFiles.write(sample())
        let small = try DocumentFiles.thumbnail(of: data, maxDimension: 128)
        let large = try DocumentFiles.thumbnail(of: data, maxDimension: 4096)
        #expect(large.width == small.width && large.height == small.height)
    }

    @Test func junkIsRejected() {
        #expect(throws: DocumentFiles.FileError.unrecognized) { try DocumentFiles.read(Data("hello".utf8)) }
        #expect(throws: (any Error).self) { try DocumentFiles.read(Data("bplist00 nonsense".utf8)) }
    }
}
