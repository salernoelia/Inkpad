import Foundation
import InkFormats
import InkGeometry
import InkModel
import Testing

@Suite struct ArchiveTests {
    private func failure(_ archive: DrawingArchive) -> DrawingArchiveError? {
        do {
            _ = try archive.readDrawing()
            return nil
        } catch {
            return error as? DrawingArchiveError
        }
    }

    private func edit(_ archive: inout DrawingArchive, _ entry: String, _ from: String, _ to: String) throws {
        let text = String(decoding: try #require(archive.entries[entry]), as: UTF8.self)
        try #require(text.contains(from))
        archive.entries[entry] = Data(text.replacingOccurrences(of: from, with: to).utf8)
    }

    @Test func roundTripIsExact() throws {
        let drawing = SampleDrawing.make()
        let archive = try DrawingArchive(drawing: drawing, thumbnail: SampleImage.png)
        let restored = try archive.readDrawing()
        // Including identifiers and the identifier counter.
        #expect(restored == drawing)
        #expect(restored.lastID == drawing.lastID)
        #expect(archive.thumbnail == SampleImage.png)
        #expect(Set(archive.entries.keys) == [
            "manifest.json", "drawing.json", "thumbnail.png", "images/" + ImageID(hashing: SampleImage.png).sha256,
        ])
        #expect(try DrawingArchive(drawing: restored, thumbnail: SampleImage.png) == archive)
    }

    @Test(arguments: Goldens.names)
    func legacyDocumentsRoundTrip(name: String) throws {
        let drawing = try Goldens.load(name).result.drawing
        #expect(try DrawingArchive(drawing: drawing).readDrawing() == drawing)
    }

    @Test func identifiersSurviveEditing() throws {
        var drawing = Drawing(size: Size2(100, 100))
        let first = drawing.append(Element(content: .group([])))
        let second = drawing.append(Element(content: .group([])))
        _ = drawing.makeElementID()
        drawing.removeElements([first])
        drawing.layers.insert(InkLayer(id: drawing.makeLayerID(), name: "Below"), at: 0)

        var restored = try DrawingArchive(drawing: drawing).readDrawing()
        #expect(restored == drawing)
        #expect(restored.element(second) != nil)
        // New identifiers never collide with ones already handed out.
        #expect(restored.makeElementID().raw == drawing.lastID + 1)
    }

    @Test func duplicateIdentifiersAreReplaced() throws {
        var drawing = Drawing(size: Size2(100, 100))
        drawing.layers[0].elements = [Element(id: ElementID(7), content: .group([])),
                                      Element(id: ElementID(7), content: .group([]))]
        let restored = try DrawingArchive(drawing: drawing).readDrawing()
        #expect(Set(restored.allElements.map(\.id)).count == 2)
    }

    @Test func unusedImagesAreNotWritten() throws {
        var drawing = Drawing(size: Size2(100, 100))
        _ = drawing.addImage(ImageAsset(data: SampleImage.gif, pixelSize: Size2(5, 7), mimeType: "image/gif"))
        let archive = try DrawingArchive(drawing: drawing)
        #expect(archive.entries.keys.allSatisfy { !$0.hasPrefix("images/") })
        #expect(try archive.readDrawing().images.isEmpty)
    }

    @Test func unknownEntriesAreIgnored() throws {
        var archive = try DrawingArchive(drawing: SampleDrawing.make())
        archive.entries["future/feature.bin"] = Data([1, 2, 3])
        #expect(try archive.readDrawing() == SampleDrawing.make())
        #expect(archive.thumbnail == nil)
    }

    @Test(arguments: ["manifest.json", "drawing.json"])
    func missingEntries(name: String) throws {
        var archive = try DrawingArchive(drawing: SampleDrawing.make())
        archive.entries[name] = nil
        #expect(failure(archive) == .missingEntry(name))
    }

    @Test func missingAndCorruptImages() throws {
        var archive = try DrawingArchive(drawing: SampleDrawing.make())
        let name = "images/" + ImageID(hashing: SampleImage.png).sha256
        archive.entries[name] = SampleImage.gif
        #expect(failure(archive) == .corruptImage(name))
        archive.entries[name] = nil
        #expect(failure(archive) == .missingEntry(name))
    }

    @Test(arguments: [1, 3])
    func otherMajorVersions(version: Int) throws {
        var archive = try DrawingArchive(drawing: SampleDrawing.make())
        try edit(&archive, "manifest.json", "\"formatVersion\":2", "\"formatVersion\":\(version)")
        #expect(failure(archive) == .unsupportedVersion(version))
    }

    @Test func garbageIsATypedError() throws {
        var archive = try DrawingArchive(drawing: SampleDrawing.make())
        archive.entries["drawing.json"] = Data("{\"size\":".utf8)
        guard case .invalidDrawing = failure(archive) else {
            Issue.record("expected invalidDrawing")
            return
        }
        archive.entries["drawing.json"] = Data(String(repeating: "[", count: 1_000_000).utf8)
        guard case .invalidDrawing = failure(archive) else {
            Issue.record("expected invalidDrawing")
            return
        }
        archive.entries["manifest.json"] = Data("nope".utf8)
        guard case .invalidManifest = failure(archive) else {
            Issue.record("expected invalidManifest")
            return
        }
    }

    @Test func outOfRangeValuesAreBroughtIntoRange() throws {
        var drawing = Drawing(size: Size2(100, 100))
        let stops = [GradientStop(color: rgb(1, 2, 3), ratio: 0), GradientStop(color: rgb(4, 5, 6), ratio: 1)]
        drawing.append(Element(content: .path(.line(from: .zero, to: Vec2(1, 1)), Style(
            fill: .gradient(InkGradient(stops: stops)), stroke: LineStyle(width: 3, dash: [2, 1]))), opacity: 0.5))
        var archive = try DrawingArchive(drawing: drawing)
        // Values that would crash colour conversion or dash handling.
        try edit(&archive, "drawing.json", "\"hue\":0,", "\"hue\":-1e300,")
        try edit(&archive, "drawing.json", "\"dash\":[2,1]", "\"dash\":[1e300,-4]")
        try edit(&archive, "drawing.json", "\"opacity\":0.5", "\"opacity\":17")
        var text = String(decoding: archive.entries["drawing.json"]!, as: UTF8.self)
        text = text.replacing(/"stops":\[.*?\}\]/, with: "\"stops\":[]")
        archive.entries["drawing.json"] = Data(text.utf8)

        let element = try #require(try archive.readDrawing().allElements.first)
        #expect(element.opacity == 1)
        let stroke = try #require(element.style?.stroke)
        _ = stroke.color.rgb
        _ = stroke.effectiveDash
        let gradient = try #require(element.style?.fill?.gradient)
        #expect(gradient.stops.count == 1)
        _ = gradient.color(at: 0.5)
    }

    @Test func nonFiniteValuesDoNotPreventSaving() throws {
        var drawing = Drawing(size: Size2(100, 100))
        drawing.append(Element(content: .path(.line(from: Vec2(.nan, 0), to: Vec2(.infinity, 1)), Style())))
        let restored = try DrawingArchive(drawing: drawing).readDrawing()
        #expect(restored.allElements.first?.path?.isFinite == true)
    }

    @Test func nestedGroups() throws {
        func nested(_ depth: Int) -> Drawing {
            var element = Element(content: .path(.line(from: .zero, to: Vec2(1, 1)), Style()))
            for _ in 0..<depth { element = Element(content: .group([element])) }
            var drawing = Drawing(size: Size2(100, 100))
            drawing.append(element)
            return drawing
        }
        let ordinary = nested(40)
        #expect(try DrawingArchive(drawing: ordinary).readDrawing() == ordinary)
        let fragment = ElementFragment(elements: ordinary.allElements)
        #expect(try ElementFragment(data: fragment.encoded()) == fragment)

        // The deepest accepted nesting survives the small stacks tests run on.
        // (The model's own `==` does not reach that far there.)
        func depth(_ drawing: Drawing) -> Int {
            var element = drawing.allElements.first
            var count = 0
            while let child = element?.children?.first {
                element = child
                count += 1
            }
            return count
        }
        let archive = try DrawingArchive(drawing: nested(127))
        #expect(depth(try archive.readDrawing()) == 127)
        // What cannot be read back is refused when writing.
        #expect(throws: DrawingArchiveError.self) { try DrawingArchive(drawing: nested(128)) }
    }

    /// Element counts that do not add up must not be accepted.
    @Test(arguments: ["\"childCount\":-1", "\"childCount\":5", "\"childCount\":1000000000"])
    func inconsistentCounts(replacement: String) throws {
        var drawing = Drawing(size: Size2(100, 100))
        drawing.append(Element(content: .group([Element(content: .group([]))])))
        var archive = try DrawingArchive(drawing: drawing)
        try edit(&archive, "drawing.json", "\"childCount\":1", replacement)
        guard case .invalidDrawing = failure(archive) else {
            Issue.record("expected invalidDrawing")
            return
        }
    }

    @Test func fragments() throws {
        let drawing = SampleDrawing.make()
        let chosen = Array(drawing.layers[1].elements.prefix(2))
        let fragment = ElementFragment(elements: chosen, from: drawing)
        #expect(fragment.images == drawing.images)
        let restored = try ElementFragment(data: fragment.encoded())
        #expect(restored == fragment)

        let plain = ElementFragment(elements: Array(drawing.layers[0].elements), from: drawing)
        #expect(plain.images.isEmpty)
    }

    @Test func damagedFragments() throws {
        let data = try ElementFragment(elements: SampleDrawing.make().allElements, from: SampleDrawing.make()).encoded()
        let text = String(decoding: data, as: UTF8.self)
        #expect(throws: DrawingArchiveError.unsupportedVersion(9)) {
            _ = try ElementFragment(data: Data(text.replacing("\"formatVersion\":2", with: "\"formatVersion\":9").utf8))
        }
        #expect(throws: DrawingArchiveError.self) { _ = try ElementFragment(data: data.prefix(data.count / 2)) }
        #expect(throws: DrawingArchiveError.self) {
            let other = SampleImage.gif.base64EncodedString()
            _ = try ElementFragment(data: Data(text.replacing(SampleImage.png.base64EncodedString(), with: other).utf8))
        }
    }
}
