import Foundation
import InkGeometry
import InkModel
import Testing
@testable import InkLegacyImport

let goldens = URL(filePath: #filePath)
    .appending(path: "../../../../../Fixtures/Goldens").standardizedFileURL

func goldenNames() -> [String] {
    ((try? FileManager.default.contentsOfDirectory(atPath: goldens.path())) ?? [])
        .filter { $0.hasSuffix(".inkpad") }.map { String($0.dropLast(7)) }.sorted()
}

struct Summary: Decodable {
    struct Node: Decodable {
        var `class`: String
        var bounds: String
        var children: [Node]?
    }
    struct Layer: Decodable {
        var name: String
        var visible: Bool
        var locked: Bool
        var opacity: Double
        var elements: [Node]
    }
    var width: Double
    var height: Double
    var layers: [Layer]
}

private func className(_ content: Element.Content) -> String {
    switch content {
    case .path: "WDPath"
    case .compoundPath: "WDCompoundPath"
    case .text: "WDText"
    case .textOnPath: "WDTextPath"
    case .image: "WDImage"
    case .group: "WDGroup"
    case .replica: "none, the legacy app had no mirrors"
    }
}

/// Text bounds depend on font layout and are checked with the renderer.
private func check(_ element: Element, _ node: Summary.Node, geometry: ElementGeometry, context: String) {
    #expect(className(element.content) == node.class, "\(context)")
    if let children = element.children {
        let expected = node.children ?? []
        #expect(children.count == expected.count, "\(context)")
        for (child, childNode) in zip(children, expected) {
            check(child, childNode, geometry: geometry, context: context)
        }
        return
    }
    guard node.class != "WDText" else { return }
    let v = legacyNumbers(node.bounds)
    guard v.count == 4, let b = geometry.bounds(of: element) else { return }
    let tolerance = 0.5 + max(v[2], v[3]) * 0.001
    #expect(abs(b.minX - v[0]) < tolerance && abs(b.minY - v[1]) < tolerance
            && abs(b.width - v[2]) < tolerance && abs(b.height - v[3]) < tolerance,
            "\(context) \(node.class): \(b) vs \(node.bounds)")
}

@Suite struct LegacyImportTests {
    @Test func fixturesExist() {
        #expect(goldenNames().count >= 20)
    }

    @Test(arguments: goldenNames())
    func importMatchesTheLegacyApp(name: String) throws {
        let data = try Data(contentsOf: goldens.appending(path: "\(name).inkpad"))
        let document = try LegacyImporter.read(data)
        let summary = try JSONDecoder().decode(Summary.self, from: Data(contentsOf: goldens.appending(path: "\(name).json")))
        let drawing = document.drawing
        let geometry = ElementGeometry(drawing: drawing, textEngine: PlaceholderTextLayoutEngine())

        #expect(drawing.size == Size2(summary.width, summary.height))
        #expect(document.thumbnail?.starts(with: [0xff, 0xd8]) == true)
        #expect(drawing.layers.count == summary.layers.count)
        for (layer, expected) in zip(drawing.layers, summary.layers) {
            #expect(layer.name == expected.name)
            #expect(layer.visible == expected.visible)
            #expect(layer.locked == expected.locked)
            #expect(abs(layer.opacity - expected.opacity) < 1e-6)
            #expect(layer.elements.count == expected.elements.count, "layer \(layer.name)")
            for (element, node) in zip(layer.elements, expected.elements) {
                check(element, node, geometry: geometry, context: "\(name)/\(layer.name)")
            }
        }
    }

    @Test func featuresSurviveImport() throws {
        func load(_ name: String) throws -> Drawing {
            try LegacyImporter.read(Data(contentsOf: goldens.appending(path: "\(name).inkpad"))).drawing
        }
        let arrows = try load("arrowheads").allElements.compactMap { $0.style?.stroke?.endArrow }
        #expect(Set(arrows).count == ArrowheadKind.allCases.count)

        let gradient = try load("gradient_radial").allElements[0].style
        #expect(gradient?.fill?.gradient?.kind == .radial)
        #expect(gradient?.fill?.gradient?.stops.count == 3)

        #expect(try load("mask").allElements[0].style?.masked?.count == 8)
        #expect(try load("compound").allElements.map { $0.style?.fillRule } == [.nonZero, .evenOdd])
        #expect(try load("blendmodes").allElements.dropFirst().map(\.blendMode) == InkBlendMode.allCases)
        #expect(try load("image").images.count == 1)
        #expect(try load("shadows").allElements.allSatisfy { $0.shadow != nil })
        #expect(try load("dashes").allElements[1].style?.stroke?.dash == [20, 8, 4, 8])

        guard case .textOnPath(_, let run, _) = try load("textpath").allElements[0].content else {
            Issue.record("expected text on path")
            return
        }
        #expect(run.startOffset == 20 && run.fontSize == 32 && run.text.hasPrefix("Text flowing"))
    }

    @Test func rejectsOtherData() {
        #expect(throws: LegacyImportError.self) { try LegacyImporter.read(Data("<svg/>".utf8)) }
        #expect(throws: LegacyImportError.self) { try LegacyImporter.read(Data()) }
        let other = try! NSKeyedArchiver.archivedData(withRootObject: ["a": 1], requiringSecureCoding: false)
        #expect(throws: LegacyImportError.self) { try LegacyImporter.read(other) }
    }

    @Test func truncatedArchivesFailCleanly() throws {
        let data = try Data(contentsOf: goldens.appending(path: "shapes.inkpad"))
        for length in [10, data.count / 3, data.count / 2, data.count - 5] {
            #expect(throws: (any Error).self) { try LegacyImporter.read(data.prefix(length)) }
        }
    }
}
