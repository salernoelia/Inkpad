import Foundation
import InkFiles
@testable import InkFormats
import InkModel
import Testing

private let root = URL(filePath: #filePath).appending(path: "../../../../..").standardizedFileURL

/// Legacy documents and the SVG files written from them.
private let fixtures: [String] = ["Fixtures/Goldens", "App/Resources/Samples"].flatMap { directory in
    ((try? FileManager.default.contentsOfDirectory(atPath: root.appending(path: directory).path)) ?? [])
        .filter { $0.hasSuffix(".inkpad") || $0.hasSuffix(".svg") }
        .map { directory + "/" + $0 }
}.sorted()

@Suite struct FastDocumentTests {
    @Test func fixturesArePresent() {
        #expect(fixtures.count >= 40)
    }

    @Test(arguments: fixtures)
    func realDocumentsAreTheSameBothWays(name: String) throws {
        let drawing = try DocumentFiles.read(Data(contentsOf: root.appending(path: name)))
        let fast = try DrawingArchive(drawing: drawing, thumbnail: nil, fast: true)
        let slow = try DrawingArchive(drawing: drawing, thumbnail: nil, fast: false)
        #expect(fast == slow)
        #expect(NodeArrays.reduce(slow.entries["drawing.json"]!) != nil)
        #expect(try slow.readDrawing(fast: true) == slow.readDrawing(fast: false))

        let fragment = ElementFragment(elements: drawing.layers.flatMap(\.elements), from: drawing)
        let data = try fragment.encoded(fast: true)
        #expect(try data == fragment.encoded(fast: false))
        #expect(try ElementFragment(data: data, fast: true) == ElementFragment(data: data, fast: false))
    }
}
