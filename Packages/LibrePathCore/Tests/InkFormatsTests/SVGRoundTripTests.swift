import Foundation
import InkFormats
import InkGeometry
import InkModel
import Testing

@Suite struct SVGRoundTripTests {
    let engine = MonoTextEngine()

    private func roundTrip(_ drawing: Drawing, thumbnail: Data? = nil) throws -> (SVGImportResult, Data) {
        let data = SVGExporter(textEngine: engine).export(drawing, thumbnail: thumbnail)
        return (try SVGImporter(textEngine: engine).importDrawing(from: data), data)
    }

    @Test func everyFeatureSurvives() throws {
        let original = SampleDrawing.make()
        let thumbnail = SampleImage.jpeg
        let (result, _) = try roundTrip(original, thumbnail: thumbnail)
        let drawing = result.drawing

        #expect(result.warnings.isEmpty, "\(result.warnings)")
        #expect(result.thumbnail == thumbnail)
        #expect(drawing.settings == original.settings)
        #expect(drawing.size == original.size)
        #expect(drawing.images == original.images)
        #expect(drawing.activeLayerIndex == original.activeLayerIndex)
        try #require(drawing.layers.count == original.layers.count)
        for (a, b) in zip(original.layers, drawing.layers) {
            #expect(a.name == b.name)
            #expect(a.visible == b.visible)
            #expect(a.locked == b.locked)
            #expect(a.opacity == b.opacity)
            #expect(a.highlightColor == b.highlightColor)
            try #require(a.elements.count == b.elements.count)
            for (i, (x, y)) in zip(a.elements, b.elements).enumerated() {
                expectSame(x, y, tolerance: 1e-4, "\(a.name)[\(i)]")
            }
        }
    }

    @Test func exportIsStableAfterOneRoundTrip() throws {
        let (first, _) = try roundTrip(SampleDrawing.make())
        let (second, firstBytes) = try roundTrip(first.drawing)
        let (_, secondBytes) = try roundTrip(second.drawing)
        #expect(String(decoding: firstBytes, as: UTF8.self) == String(decoding: secondBytes, as: UTF8.self))
    }

    /// Real documents, including hundreds of paths, groups and gradients.
    @Test(arguments: Goldens.names)
    func legacyFilesSurviveASecondTrip(name: String) throws {
        let imported = try Goldens.load(name).result.drawing
        let (result, _) = try roundTrip(imported)
        #expect(result.warnings.isEmpty, "\(result.warnings)")
        try #require(result.drawing.layers.count == imported.layers.count)
        #expect(result.drawing.images == imported.images)
        for (a, b) in zip(imported.layers, result.drawing.layers) {
            try #require(a.elements.count == b.elements.count)
            for (i, (x, y)) in zip(a.elements, b.elements).enumerated() {
                expectSame(x, y, tolerance: 1e-3, "\(a.name)[\(i)]")
            }
        }
    }

    @Test func nestedGroupsAndMasksSurvive() throws {
        let box = PathData.rectangle(Rect(x: 0, y: 0, width: 10, height: 10))
        var element = Element(content: .path(box, Style(fill: .color(rgb(1, 2, 3)))))
        for level in 0..<12 {
            element = level % 2 == 0 ? Element(content: .path(box, Style(masked: [element])))
                : Element(content: .group([element, Element(content: .path(box, Style()))]))
        }
        var drawing = Drawing(size: Size2(100, 100))
        drawing.append(element)
        let (result, _) = try roundTrip(drawing)
        let restored = try #require(result.drawing.allElements.first)
        expectSame(element, restored)
    }

    @Test func arrowheadsAreDrawnForOtherViewers() throws {
        var drawing = Drawing(size: Size2(200, 100))
        let style = Style(stroke: LineStyle(width: 4, color: rgb(0, 51, 128), endArrow: .arrow1))
        drawing.append(Element(content: .path(.line(from: Vec2(20, 50), to: Vec2(180, 50)), style)))
        let svg = String(decoding: SVGExporter(textEngine: engine).export(drawing), as: UTF8.self)

        // The line stops short of the tip and a filled head is added.
        let head = ArrowheadKind.arrow1.geometry
        let end = 180 - head.insetLength(buttCap: true) * 4
        #expect(end < 180)
        #expect(svg.contains(#"inkpad:d="M20 50L180 50""#))
        #expect(svg.contains(#"inkpad:endArrow="arrow1""#))
        let shortened = try #require(svg.firstMatch(of: /<path d="M20 50L([0-9.]+) 50" fill="none" stroke=/))
        #expect(abs(Double(shortened.1)! - end) < 1e-3)
        #expect(svg.contains(##"fill="#003380"/>"##))
    }

    @Test func textIsBrokenIntoTheEnginesLines() throws {
        var drawing = Drawing(size: Size2(200, 200))
        // Nine characters fit on a line of 95 points at size 20.
        let box = TextBox(text: "one two three four\n\nfive", fontSize: 20, alignment: .right, width: 95)
        drawing.append(Element(content: .text(box, Style(fill: .color(.black)))))
        let svg = String(decoding: SVGExporter(textEngine: engine).export(drawing), as: UTF8.self)

        let spans = svg.matches(of: /<tspan x="([0-9.]+)" y="([0-9.]+)">([^<]*)<\/tspan>/).map {
            (x: String($0.1), y: String($0.2), text: String($0.3))
        }
        #expect(spans.map(\.text) == ["one two ", "three ", "four", "five"])
        // Baselines: 16 for the first line, then every 24 points; the blank line counts.
        #expect(spans.map(\.y) == ["16", "40", "64", "112"])
        #expect(spans.allSatisfy { $0.x == "95" })
        #expect(svg.contains(#"text-anchor="end""#))
        #expect(svg.contains(#"inkpad:text="one two three four&#xA;&#xA;five""#))
    }

    @Test func longParagraphsWrapLikeTheEngine() throws {
        var drawing = Drawing(size: Size2(200, 200))
        let words = (0..<500).map { String(repeating: "w", count: 1 + $0 % 7) }.joined(separator: " ")
        drawing.append(Element(content: .text(TextBox(text: words, fontSize: 20, width: 200), Style(fill: .color(.black)))))
        let svg = String(decoding: SVGExporter(textEngine: engine).export(drawing), as: UTF8.self)
        let lines = svg.matches(of: /<tspan [^>]*>([^<]*)<\/tspan>/).map { String($0.1) }

        // Greedy wrapping: nothing is lost, every line fits and none could take
        // the next word.
        #expect(lines.joined() == words)
        for (line, next) in zip(lines, lines.dropFirst()) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            #expect(trimmed.count <= 20)
            let following = try #require(next.split(separator: " ").first)
            #expect(trimmed.count + 1 + following.count > 20)
        }
    }

    @Test func wordsLongerThanTheBoxBreakByCharacter() throws {
        var drawing = Drawing(size: Size2(200, 200))
        drawing.append(Element(content: .text(TextBox(text: "abcdefghijklm", fontSize: 20, width: 50),
                                              Style(fill: .color(.black)))))
        // A single word cannot wrap in this engine, so ask one that breaks anywhere.
        let svg = String(decoding: SVGExporter(textEngine: PlaceholderTextLayoutEngine()).export(drawing), as: UTF8.self)
        let spans = svg.matches(of: /<tspan [^>]*>([^<]*)<\/tspan>/).map { String($0.1) }
        #expect(spans == ["abcd", "efgh", "ijkl", "m"])
    }

    @Test func gradientWithoutPlacementGetsTheDefaultOne() throws {
        var drawing = Drawing(size: Size2(200, 100))
        let style = Style(fill: .gradient(.default))
        drawing.append(Element(content: .path(.rectangle(Rect(x: 10, y: 20, width: 100, height: 50)), style)))
        let (result, _) = try roundTrip(drawing)
        let placement = try #require(result.drawing.allElements.first?.style?.fillTransform)
        expectClose(placement.transformedStart, Vec2(10, 45))
        expectClose(placement.transformedEnd, Vec2(110, 45))
    }

    @Test func layerNamesBecomeValidUniqueIdentifiers() {
        var drawing = Drawing(size: Size2(100, 100))
        drawing.layers = ["1 a", "1 a", "Ünï <x>"].enumerated().map {
            InkLayer(id: LayerID(UInt64($0 + 1)), name: $1)
        }
        let svg = String(decoding: SVGExporter(textEngine: engine).export(drawing), as: UTF8.self)
        let ids = svg.matches(of: /<g id="([^"]*)"/).map { String($0.1) }
        #expect(ids == ["Layer_1_a", "Layer_1_a_2", "Ünï__x_"])
        #expect(svg.contains(#"inkpad:layerName="Ünï &lt;x&gt;""#))
    }

    @Test func controlCharactersDoNotBreakTheFile() throws {
        var drawing = Drawing(size: Size2(100, 100))
        drawing.append(Element(content: .text(TextBox(text: "a\u{0B}b\u{0}c\td", width: 80), Style(fill: .color(.black)))))
        let (result, _) = try roundTrip(drawing)
        #expect(result.drawing.allElements.first?.text == "abc\td")
    }
}
