import CoreText
import Foundation
import InkCoreGraphics
import InkGeometry
import InkModel

/// Where and how the typing view sits over the canvas.
struct TextFieldPlacement: Equatable {
    var text: String
    var fontName: String
    var fontSize: Double
    var alignment: TextAlign
    var size: Size2
    /// The view's corner and turn. Scale is already in the font and size.
    var transform: CGAffineTransform
    /// Set for text on a path, which is typed beside the path, not on it.
    var floating: Bool
    /// Matches the drawn lines, so that the caret sits on them.
    var lineHeight = 0.0

    var font: CTFont { CoreTextLayoutEngine.font(named: fontName, size: fontSize) }
}

extension CanvasController {
    /// Nil when no text is being typed.
    var textFieldPlacement: TextFieldPlacement? {
        guard let id = editor.editingText, let element = editor.drawing.element(id) ?? editor.drawing.allElements.first(where: { $0.id == id })
        else { return nil }
        let view = viewport.transform
        switch element.content {
        case .text(let box, _):
            let t = box.transform
            let full = CGAffineTransform(a: t.a, b: t.b, c: t.c, d: t.d, tx: t.tx, ty: t.ty).concatenating(view)
            let scale = max(0.01, abs(full.a * full.d - full.b * full.c).squareRoot())
            let height = editor.textEngine.layout(box).naturalSize.height
            var result = TextFieldPlacement(
                text: box.text, fontName: box.fontName, fontSize: box.fontSize * scale, alignment: box.alignment,
                // Core Text breaks at exactly the box width; a hair more keeps
                // the typing view from breaking earlier than the drawing.
                size: Size2(box.width * scale + 1, height * scale),
                transform: CGAffineTransform(scaleX: 1 / scale, y: 1 / scale).concatenating(full), floating: false)
            result.lineHeight = editor.textEngine.linePitch(of: box) * scale
            result.size.height = max(result.size.height, result.lineHeight) + result.lineHeight
            return result
        case .textOnPath(let path, let run, _):
            guard let bounds = path.bounds else { return nil }
            let corners = bounds.corners.map { viewport.toView($0) }
            let bottom = corners.map(\.y).max() ?? 0
            let middle = corners.map(\.x).reduce(0, +) / Double(corners.count)
            let width = min(320, viewport.size.width - 32)
            return TextFieldPlacement(
                text: run.text, fontName: "Helvetica", fontSize: 17, alignment: .center, size: Size2(width, 40),
                transform: CGAffineTransform(translationX: max(16, middle - width / 2), y: bottom + 24), floating: true)
        default:
            return nil
        }
    }
}
