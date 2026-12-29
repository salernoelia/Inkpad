import Foundation
import InkFormats
import InkGeometry
import InkModel
import Testing

/// Word wrapping with every character half an em wide, like a tidy monospace
/// font: line height 1.2 em, baseline 0.8 em below the top of the line.
struct MonoTextEngine: TextLayoutEngine {
    func layout(_ box: TextBox) -> TextLayout {
        let advance = box.fontSize * 0.5
        var lines: [String] = []
        for paragraph in box.text.split(separator: "\n", omittingEmptySubsequences: false) {
            var line = ""
            var length = 0
            for word in paragraph.split(separator: " ", omittingEmptySubsequences: false) {
                let added = word.count
                if Double(line.isEmpty ? added : length + 1 + added) * advance > box.width, !line.isEmpty {
                    lines.append(line)
                    line = String(word)
                    length = added
                } else if line.isEmpty {
                    line = String(word)
                    length = added
                } else {
                    line += " "
                    line += word
                    length += 1 + added
                }
            }
            lines.append(line)
        }
        var glyphs: [[PathData]] = []
        for (row, line) in lines.enumerated() {
            for (column, character) in line.enumerated() where character != " " {
                let rect = Rect(x: Double(column) * advance, y: Double(row) * box.fontSize * 1.2,
                                width: advance, height: box.fontSize * 0.8)
                glyphs.append([PathData.rectangle(rect).transformed(box.transform)])
            }
        }
        return TextLayout(glyphs: glyphs, naturalSize: Size2(box.width, Double(lines.count) * box.fontSize * 1.2))
    }

    func layout(_ run: TextRun, along path: PathData) -> TextLayout {
        PlaceholderTextLayoutEngine().layout(run, along: path)
    }
}

/// A colour that survives being written as `#rrggbb`.
func rgb(_ r: Int, _ g: Int, _ b: Int, _ alpha: Double = 1) -> InkColor {
    InkColor(red: Double(r) / 255, green: Double(g) / 255, blue: Double(b) / 255, alpha: alpha)
}

func importSVG(_ body: String, attributes: String = #"width="400" height="300""#) throws -> SVGImportResult {
    let svg = """
    <svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" \
    xmlns:inkpad="http://taptrix.com/inkpad/svg_extensions" \(attributes)>\(body)</svg>
    """
    return try SVGImporter(textEngine: MonoTextEngine()).importDrawing(from: Data(svg.utf8))
}

func elements(_ body: String, attributes: String = #"width="400" height="300""#) throws -> [Element] {
    try importSVG(body, attributes: attributes).drawing.layers.flatMap(\.elements)
}

func expectClose(_ a: Vec2, _ b: Vec2, _ tolerance: Double = 1e-3, sourceLocation: SourceLocation = #_sourceLocation) {
    #expect(a.distance(to: b) <= tolerance, "\(a) is not \(b)", sourceLocation: sourceLocation)
}

func expectClose(_ a: Rect?, _ b: Rect, _ tolerance: Double = 1e-3, sourceLocation: SourceLocation = #_sourceLocation) {
    guard let a else {
        Issue.record("no rectangle", sourceLocation: sourceLocation)
        return
    }
    let error = max(abs(a.minX - b.minX), abs(a.minY - b.minY), abs(a.maxX - b.maxX), abs(a.maxY - b.maxY))
    #expect(error <= tolerance, "\(a) is not \(b)", sourceLocation: sourceLocation)
}

/// Compares two values field by field through their encoded form, allowing
/// numbers to differ by `tolerance`. Identifiers are ignored.
func expectSame<T: Encodable>(_ a: T, _ b: T, tolerance: Double = 1e-5, _ label: String = "",
                              sourceLocation: SourceLocation = #_sourceLocation) {
    func object(_ value: T) -> Any {
        let data = try! JSONEncoder().encode([value])
        return try! JSONSerialization.jsonObject(with: data)
    }
    var differences: [String] = []
    func compare(_ x: Any, _ y: Any, _ path: String) {
        switch (x, y) {
        case let (x as [String: Any], y as [String: Any]):
            for key in Set(x.keys).union(y.keys).sorted() where key != "id" {
                guard let l = x[key], let r = y[key] else {
                    differences.append("\(path).\(key) only on one side")
                    continue
                }
                compare(l, r, "\(path).\(key)")
            }
        case let (x as [Any], y as [Any]):
            if x.count != y.count {
                differences.append("\(path) has \(x.count) and \(y.count) items")
            } else {
                for (i, (l, r)) in zip(x, y).enumerated() { compare(l, r, "\(path)[\(i)]") }
            }
        case let (x as NSNumber, y as NSNumber):
            if abs(x.doubleValue - y.doubleValue) > tolerance { differences.append("\(path): \(x) / \(y)") }
        case let (x as String, y as String):
            if x != y { differences.append("\(path): \(x) / \(y)") }
        default:
            differences.append("\(path): \(x) / \(y)")
        }
    }
    compare(object(a), object(b), "")
    #expect(differences.isEmpty, "\(label) \(differences.prefix(8).joined(separator: "; "))", sourceLocation: sourceLocation)
}

/// Small but valid image files, as far as their headers go.
enum SampleImage {
    static let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAIAAAADCAIAAAA2iEnWAAAADElEQVR4nGP4z4AKAC3fA/1sQkV9AAAAAElFTkSuQmCC")!
    static let gif: Data = Data("GIF89a".utf8) + Data([0x05, 0x00, 0x07, 0x00, 0x00, 0x00, 0x00])
    /// SOI, an APP0 segment, then a baseline frame header of 300 by 200.
    static let jpeg = Data([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x04, 0x00, 0x00,
                            0xFF, 0xC0, 0x00, 0x0B, 0x08, 0x00, 0xC8, 0x01, 0x2C, 0x01, 0x01, 0x11, 0x00, 0xFF, 0xD9])
}

/// A drawing that uses every feature the model has.
enum SampleDrawing {
    static func make() -> Drawing {
        var images: [ImageID: ImageAsset] = [:]
        let imageID = ImageID(hashing: SampleImage.png)
        images[imageID] = ImageAsset(data: SampleImage.png, pixelSize: Size2(2, 3), mimeType: "image/png")

        let linear = InkGradient(kind: .linear, stops: [
            GradientStop(color: rgb(255, 0, 0), ratio: 0), GradientStop(color: rgb(255, 255, 0), ratio: 0.25),
            GradientStop(color: rgb(0, 0, 255, 0.5), ratio: 1),
        ])
        let radial = InkGradient(kind: .radial, stops: [
            GradientStop(color: rgb(10, 20, 30), ratio: 0), GradientStop(color: rgb(200, 100, 50), ratio: 1),
        ])
        let shadow = DropShadow(color: rgb(128, 0, 128, 0.6), radius: 8, offset: 14, angle: 0.75)
        let oval = PathData.oval(in: Rect(x: 20, y: 30, width: 120, height: 80))
        let line = PathData(nodes: [
            BezierNode(inPoint: Vec2(40, 200), anchor: Vec2(40, 200), outPoint: Vec2(90, 150)),
            BezierNode(inPoint: Vec2(160, 250), anchor: Vec2(220, 200), outPoint: Vec2(220, 200)),
        ])

        let shapes: [Element] = [
            Element(content: .path(oval, Style(
                fill: .gradient(linear),
                fillTransform: FillTransform(start: Vec2(20, 70), end: Vec2(140, 70),
                                             transform: .rotation(0.3, around: Vec2(80, 70))),
                stroke: LineStyle(width: 5, cap: .round, join: .round, color: rgb(0, 51, 128), dash: [8, 4, 0, 0]))),
                    opacity: 0.5, blendMode: .multiply, shadow: shadow),
            Element(content: .path(line, Style(
                fill: .color(rgb(1, 2, 3, 0.25)),
                stroke: LineStyle(width: 4, cap: .butt, join: .miter, color: rgb(0, 128, 0, 0.5),
                                  startArrow: .arrow1, endArrow: .closedDiamond))), blendMode: .softLight),
            // Too short for its arrows, which must still be remembered.
            Element(content: .path(.line(from: Vec2(0, 0), to: Vec2(3, 0)), Style(
                stroke: LineStyle(width: 4, color: rgb(9, 9, 9), endArrow: .openCircle)))),
            Element(content: .compoundPath(
                [.oval(in: Rect(x: 200, y: 20, width: 90, height: 90)), .oval(in: Rect(x: 220, y: 40, width: 50, height: 50))],
                Style(fill: .gradient(radial),
                      fillTransform: FillTransform(start: Vec2(245, 65), end: Vec2(270, 90)),
                      stroke: LineStyle(width: 2, cap: .square, join: .bevel, color: .black), fillRule: .evenOdd))),
            Element(content: .compoundPath([.rectangle(Rect(x: 300, y: 20, width: 30, height: 30))],
                                           Style(fill: .color(rgb(77, 77, 204))))),
            Element(content: .compoundPath(
                [.line(from: Vec2(10, 280), to: Vec2(100, 280)), .line(from: Vec2(120, 280), to: Vec2(200, 290))],
                Style(stroke: LineStyle(width: 3, color: rgb(5, 6, 7), startArrow: .tShape, endArrow: .arrow2)))),
        ]

        let square = Element(content: .path(.rectangle(Rect(x: 10, y: 10, width: 40, height: 40)),
                                            Style(fill: .color(rgb(255, 0, 0)))))
        let picture = Element(content: .image(imageID, Transform.scale(20, 20).concatenating(.rotation(0.4))
            .concatenating(.translation(100, 60))), opacity: 0.7, shadow: shadow)
        let hidden: [Element] = [
            Element(content: .group([
                Element(content: .group([square])),
                Element(content: .group([])),
                picture,
            ]), opacity: 0.6, blendMode: .screen, shadow: shadow),
            Element(content: .path(oval, Style(
                fill: .color(rgb(242, 242, 204)),
                stroke: LineStyle(width: 6, color: .black),
                masked: [square, picture])), opacity: 0.9, shadow: shadow),
            Element(content: .compoundPath(
                [.oval(in: Rect(x: 0, y: 0, width: 50, height: 50)), .oval(in: Rect(x: 10, y: 10, width: 30, height: 30))],
                Style(fillRule: .evenOdd, masked: [square]))),
            Element(content: .path(line, Style(
                fill: .gradient(linear),
                fillTransform: FillTransform(start: Vec2(40, 200), end: Vec2(220, 200)),
                stroke: LineStyle(width: 3, color: rgb(1, 1, 1), endArrow: .arrow3), masked: [square]))),
        ]

        let turned = Transform.rotation(0.5).concatenating(.translation(60, 40))
        let box = TextBox(text: "Sphinx of <black> & \"quartz\",\njudge  my vow.\n", fontName: "Helvetica-Bold",
                          fontSize: 20, alignment: .center, width: 160, transform: turned)
        let run = TextRun(text: "Around & around ]]> we go", fontName: "Courier", fontSize: 18, startOffset: 12.5,
                          transform: .rotation(0.2, around: Vec2(80, 70)))
        let textFill = Style(fill: .gradient(linear),
                             fillTransform: FillTransform(start: Vec2(60, 40), end: Vec2(220, 120)),
                             stroke: LineStyle(width: 1.5, cap: .round, join: .round, color: .black))
        var maskedText = textFill
        maskedText.masked = [square]
        let texts: [Element] = [
            Element(content: .text(box, textFill), opacity: 0.8, shadow: shadow),
            Element(content: .text(TextBox(text: "Right", alignment: .right, width: 90,
                                           transform: .scale(2, 2)), Style(fill: .color(rgb(13, 13, 13))))),
            Element(content: .text(box, maskedText)),
            Element(content: .textOnPath(oval, run, textFill), blendMode: .darken),
            Element(content: .textOnPath(oval, run, maskedText), opacity: 0.4),
        ]

        let layers = [
            InkLayer(id: LayerID(0), name: "Shapes & <\"things\">", highlightColor: rgb(1, 100, 200), elements: shapes),
            InkLayer(id: LayerID(0), name: "Layer 2", visible: false, locked: true, opacity: 0.5,
                     highlightColor: rgb(200, 100, 1), elements: hidden),
            InkLayer(id: LayerID(0), name: "Layer 2", highlightColor: rgb(5, 5, 5), elements: texts),
            InkLayer(id: LayerID(0), name: "Empty", highlightColor: rgb(5, 250, 5)),
        ]
        var settings = DrawingSettings(units: .millimeters, snapToPoints: true, snapToEdges: true, snapToGrid: true,
                                       dynamicGuides: true, showGrid: true, gridSpacing: 14.5,
                                       isolateActiveLayer: true, outlineMode: true, rulersVisible: true)
        settings.guides = [RulerGuide(.vertical, at: 120.5), RulerGuide(.horizontal, at: -3)]
        settings.showsGuides = false
        return Drawing(size: Size2(595.28, 841.89), settings: settings, layers: layers, activeLayerIndex: 1, images: images)
    }
}
