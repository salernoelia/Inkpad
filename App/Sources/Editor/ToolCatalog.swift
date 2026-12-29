import InkEditing
import SwiftUI

extension ToolKind {
    var title: LocalizedStringResource {
        switch self {
        case .select: "Rectangle Select"
        case .lassoSelect: "Lasso Select"
        case .lineSelect: "Line Select"
        case .directSelect: "Point Select"
        case .pen: "Pen"
        case .addAnchor: "Add Anchor"
        case .width: "Width"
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
        case .areaFill: "Fill Area"
        case .scale: "Scale"
        case .rotate: "Rotate"
        case .mirror: "Mirror"
        case .repeating: "Repeat"
        case .warp: "Warp"
        case .shapeBuilder: "Shape Builder"
        }
    }

    /// SF Symbols has no pen nib and no hollow pointer, so those two bring their own.
    var icon: Image {
        self == .pen || self == .directSelect ? Image(symbol) : Image(systemName: symbol)
    }

    var symbol: String {
        switch self {
        case .select: "cursorarrow"
        case .lassoSelect: "lasso"
        case .lineSelect: "cursorarrow.motionlines"
        case .directSelect: "pointer.outline"
        case .pen: "tool.nib"
        case .addAnchor: "plus.circle"
        case .width: "point.topleft.down.to.point.bottomright.curvepath"
        case .scissors: "scissors"
        case .freehand: "pencil.tip"
        case .closedFreehand: "scribble"
        case .eraser: "eraser"
        case .rectangle: "rectangle"
        case .oval: "circle"
        case .star: "star"
        case .polygon: "hexagon"
        case .line: "line.diagonal"
        case .spiral: "hurricane"
        case .text: "textformat"
        case .eyedropper: "eyedropper"
        case .areaFill: "drop.fill"
        case .scale: "arrow.up.left.and.arrow.down.right"
        case .rotate: "arrow.trianglehead.2.clockwise.rotate.90"
        case .mirror: "flip.horizontal"
        case .repeating: "square.grid.3x3"
        case .warp: "flag"
        case .shapeBuilder: "square.on.square.intersection.dashed"
        }
    }

    /// Single-key shortcut used while the canvas has focus.
    var key: String? {
        switch self {
        case .select: "v"
        case .lassoSelect: "q"
        case .lineSelect: "w"
        case .directSelect: "a"
        case .pen: "p"
        case .addAnchor: "+"
        case .width: "u"
        case .scissors: "c"
        case .freehand: "n"
        case .eraser: "e"
        case .rectangle: "m"
        case .oval: "l"
        case .text: "t"
        case .eyedropper: "i"
        case .areaFill: "k"
        case .scale: "s"
        case .rotate: "r"
        case .mirror: "o"
        case .warp: "b"
        case .shapeBuilder: "j"
        default: nil
        }
    }
}
