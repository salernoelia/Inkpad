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

    /// The tool's name, what it does and its key, for its tooltip.
    var tip: Tip {
        Tip(title, use, shortcut: key.map { KeyboardShortcut(KeyEquivalent(Character($0)), modifiers: []) })
    }

    private var use: LocalizedStringResource {
        switch self {
        case .select: "Selects objects by clicking them or dragging a rectangle over them"
        case .lassoSelect: "Selects objects inside a freehand loop drawn around them"
        case .lineSelect: "Selects the objects that a dragged line crosses"
        case .directSelect: "Picks single anchors and handles to edit the shape of a path"
        case .pen: "Draws paths point by point; drag at a point to shape a curve"
        case .addAnchor: "Adds an anchor where you click a selected path, and removes one you click"
        case .scissors: "Cuts a path where you click it, or splits it at the anchor you click"
        case .freehand: "Draws a freehand line, smoothed and with width from pressure or speed"
        case .closedFreehand: "Draws a freehand shape that closes itself and is filled"
        case .eraser: "Erases parts of paths and shapes wherever you drag over them"
        case .width: "Makes a stroke wider or narrower at any place along it"
        case .rectangle: "Draws a rectangle; hold Shift for a square"
        case .oval: "Draws an ellipse; hold Shift for a circle"
        case .star: "Draws a star with an adjustable number of points and inner radius"
        case .polygon: "Draws a regular polygon, starting from its center"
        case .line: "Draws a straight line; hold Shift to snap it to 45-degree steps"
        case .spiral: "Draws a spiral that shrinks with each quarter turn"
        case .text: "Creates a text box by dragging, or edits text by clicking it"
        case .eyedropper: "Copies the look of a clicked object and applies it to the selection"
        case .areaFill: "Fills the enclosed areas you click or drag over with a color"
        case .scale: "Scales the selection by dragging its handles"
        case .rotate: "Turns the selection around its pivot point; hold Shift to snap to 45°"
        case .mirror: "Repeats the drawing as mirror images around a line or a center"
        case .repeating: "Repeats the clicked object in a grid or in a circle"
        case .warp: "Bends the clicked object into a preset shape and keeps it editable"
        case .shapeBuilder: "Joins or removes the areas where overlapping shapes meet"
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
