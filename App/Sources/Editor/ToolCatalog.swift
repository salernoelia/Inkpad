import InkEditing
import SwiftUI

extension ToolKind {
    var title: LocalizedStringResource {
        switch self {
        case .select: "Select"
        case .groupSelect: "Group Select"
        case .pen: "Pen"
        case .addAnchor: "Add Anchor"
        case .scissors: "Scissors"
        case .freehand: "Brush"
        case .closedFreehand: "Closed Brush"
        case .eraser: "Eraser"
        case .rectangle: "Rectangle"
        case .oval: "Oval"
        case .star: "Star"
        case .polygon: "Polygon"
        case .line: "Line"
        case .spiral: "Spiral"
        case .text: "Text"
        case .eyedropper: "Eyedropper"
        case .scale: "Scale"
        case .rotate: "Rotate"
        case .mirror: "Mirror"
        case .repeating: "Repeat"
        }
    }

    /// SF Symbols has no pen nib, so the pen tool brings its own.
    var icon: Image {
        self == .pen ? Image(symbol) : Image(systemName: symbol)
    }

    private var symbol: String {
        switch self {
        case .select: "cursorarrow"
        case .groupSelect: "cursorarrow.and.square.on.square.dashed"
        case .pen: "tool.nib"
        case .addAnchor: "plus.circle"
        case .scissors: "scissors"
        case .freehand: "pencil.tip"
        case .closedFreehand: "lasso"
        case .eraser: "eraser"
        case .rectangle: "rectangle"
        case .oval: "circle"
        case .star: "star"
        case .polygon: "hexagon"
        case .line: "line.diagonal"
        case .spiral: "hurricane"
        case .text: "textformat"
        case .eyedropper: "eyedropper"
        case .scale: "arrow.up.left.and.arrow.down.right"
        case .rotate: "arrow.trianglehead.2.clockwise.rotate.90"
        case .mirror: "flip.horizontal"
        case .repeating: "square.grid.3x3"
        }
    }

    /// Single-key shortcut used while the canvas has focus.
    var key: String? {
        switch self {
        case .select: "v"
        case .groupSelect: "a"
        case .pen: "p"
        case .addAnchor: "+"
        case .scissors: "c"
        case .freehand: "n"
        case .eraser: "e"
        case .rectangle: "m"
        case .oval: "l"
        case .text: "t"
        case .eyedropper: "i"
        case .scale: "s"
        case .rotate: "r"
        case .mirror: "o"
        default: nil
        }
    }

    /// Tools that share one button.
    static let groups: [[ToolKind]] = [
        [.select, .groupSelect],
        [.pen, .addAnchor],
        [.freehand, .closedFreehand],
        [.scissors],
        [.eraser],
        [.rectangle, .oval, .line, .polygon, .star, .spiral],
        [.text],
        [.eyedropper],
        [.scale, .rotate],
        [.mirror, .repeating],
    ]
}
