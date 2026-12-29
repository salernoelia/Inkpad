import Foundation
import InkFormats
import InkGeometry
import InkModel
import Testing

/// The SVG files in `Fixtures/Goldens` were written by the legacy app. Each has
/// a JSON sibling describing the document it was exported from.
enum Goldens {
    static let directory: URL = {
        var url = URL(fileURLWithPath: #filePath)
        while url.pathComponents.count > 1 {
            url.deleteLastPathComponent()
            let candidate = url.appendingPathComponent("Fixtures/Goldens")
            if FileManager.default.fileExists(atPath: candidate.path) { return candidate }
        }
        return url
    }()

    static let names: [String] = ((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? [])
        .filter { $0.hasSuffix(".svg") }.map { String($0.dropLast(4)) }.sorted()

    struct Document: Decodable {
        var width: Double
        var height: Double
        var layers: [Layer]

        struct Layer: Decodable {
            var name: String
            var visible: Bool
            var opacity: Double
            var elements: [Item]
        }

        struct Item: Decodable {
            var bounds: String
            var `class`: String
            var children: [Item]?

            var rect: Rect {
                let v = bounds.split(separator: " ").compactMap { Double($0) }
                return Rect(x: v[0], y: v[1], width: v[2], height: v[3])
            }
        }
    }

    static func load(_ name: String) throws -> (result: SVGImportResult, expected: Document) {
        let svg = try Data(contentsOf: directory.appendingPathComponent(name + ".svg"))
        let json = try Data(contentsOf: directory.appendingPathComponent(name + ".json"))
        let result = try SVGImporter(textEngine: PlaceholderTextLayoutEngine()).importDrawing(from: svg)
        return (result, try JSONDecoder().decode(Document.self, from: json))
    }
}

@Suite struct GoldenTests {
    @Test func fixturesArePresent() {
        #expect(Goldens.names.count >= 20)
    }

    /// Text needs real fonts, and legacy SVG keeps arrowheads only as loose
    /// outlines, so neither can be compared by bounds.
    private static func comparesBounds(_ name: String, _ item: Goldens.Document.Item) -> Bool {
        item.class != "WDText" && name != "arrowheads"
    }

    private func compare(_ name: String, _ elements: [Element], _ items: [Goldens.Document.Item],
                         _ geometry: ElementGeometry, _ path: String) {
        #expect(elements.count == items.count, "\(name) \(path)")
        for (i, (element, item)) in zip(elements, items).enumerated() {
            let here = "\(path)/\(i)"
            if let children = item.children {
                compare(name, element.children ?? [], children, geometry, here)
            }
            guard Self.comparesBounds(name, item) else { continue }
            switch item.class {
            case "WDPath": #expect(element.path != nil, "\(name) \(here) should be a path")
            case "WDCompoundPath": #expect(element.contours.count >= 1, "\(name) \(here) should be compound")
            case "WDGroup": #expect(element.isGroup, "\(name) \(here) should be a group")
            case "WDImage": if case .image = element.content {} else { Issue.record("\(name) \(here) should be an image") }
            case "WDTextPath": if case .textOnPath = element.content {} else { Issue.record("\(name) \(here) should be text on a path") }
            default: break
            }
            // Bounds of a group include its text, which needs real fonts.
            if item.class == "WDGroup" { continue }
            guard let bounds = geometry.bounds(of: element) else {
                Issue.record("\(name) \(here) has no bounds")
                continue
            }
            let expected = item.rect
            let error = max(abs(bounds.minX - expected.minX), abs(bounds.minY - expected.minY),
                            abs(bounds.maxX - expected.maxX), abs(bounds.maxY - expected.maxY))
            #expect(error <= 0.5, "\(name) \(here): \(bounds) expected \(expected)")
        }
    }

    @Test(arguments: Goldens.names)
    func importMatchesTheLegacyDocument(name: String) throws {
        let (result, expected) = try Goldens.load(name)
        let drawing = result.drawing

        #expect(abs(drawing.size.width - expected.width) < 0.01)
        #expect(abs(drawing.size.height - expected.height) < 0.01)
        #expect(result.thumbnail?.starts(with: [0xFF, 0xD8]) == true)
        #expect(result.warnings.isEmpty, "\(result.warnings)")

        // The legacy exporter leaves empty layers out.
        let layers = expected.layers.filter { !$0.elements.isEmpty }
        try #require(drawing.layers.map(\.name) == layers.map(\.name))
        let geometry = ElementGeometry(drawing: drawing, textEngine: PlaceholderTextLayoutEngine())
        for (layer, legacy) in zip(drawing.layers, layers) {
            #expect(layer.visible == legacy.visible)
            #expect(abs(layer.opacity - legacy.opacity) < 1e-4)
            compare(name, layer.elements, legacy.elements, geometry, layer.name)
        }
    }
}
