import InkEditing
import InkGeometry
import InkModel
import SwiftUI

/// One action, described once and used by menus, toolbars and shortcuts.
struct AppCommand: Identifiable {
    let id: String
    let title: LocalizedStringResource
    let symbol: String
    var shortcut: KeyboardShortcut?
    /// What it is for, shown with the name in its tooltip.
    var use: LocalizedStringResource?
    /// For settings: whether it is on, which menus show with a tick.
    var isOn: (@MainActor (EditorModel) -> Bool)?
    let isEnabled: @MainActor (EditorModel) -> Bool
    let perform: @MainActor (EditorModel) -> Void

    /// An action of the editor's menus, which says when it applies. Without
    /// `perform`, the editor carries it out.
    init(_ action: MenuAction, _ title: LocalizedStringResource, _ symbol: String,
         shortcut: KeyboardShortcut? = nil, perform: (@MainActor (EditorModel) -> Void)? = nil) {
        id = action.rawValue
        use = action.use
        self.title = title
        self.symbol = symbol
        self.shortcut = shortcut
        isEnabled = { model in model.observe { $0.isAvailable(action) } }
        self.perform = perform ?? { $0.editor.run(action) }
    }

    init(_ id: String, _ title: LocalizedStringResource, _ symbol: String, shortcut: KeyboardShortcut? = nil,
         isEnabled: @escaping @MainActor (EditorModel) -> Bool = { _ in true },
         perform: @escaping @MainActor (EditorModel) -> Void) {
        self.id = id
        use = Self.use(of: id)
        self.title = title
        self.symbol = symbol
        self.shortcut = shortcut
        self.isEnabled = isEnabled
        self.perform = perform
    }

    var tip: Tip { Tip(title, use ?? title, shortcut: shortcut) }

    /// The uses of the commands that are not actions of the editor's menus.
    private static func use(of id: String) -> LocalizedStringResource? {
        switch id {
        case "undo": "Reverses the last change"
        case "redo": "Brings back the change that was last undone"
        case "zoomIn": "Enlarges the view of the canvas"
        case "zoomOut": "Shrinks the view of the canvas to show more of the drawing"
        case "zoomFit": "Zooms so that the whole page fits in the window"
        case "zoomActual": "Shows the drawing at its actual size"
        case "outline": "Shows objects only as outlines, without fills"
        case "grid": "Shows the grid behind the drawing"
        case "rulers": "Shows rulers along the edges of the canvas"
        case "showGuides": "Shows or hides the guide lines you have placed"
        case "snapGrid": "Makes objects and points snap to the grid lines"
        case "snapPoints": "Makes objects and points snap to other points"
        case "snapEdges": "Makes objects snap to the edges of other objects"
        case "guides": "Shows guides while you move objects, to line them up with others"
        case "isolate": "Shows and edits only the active layer, leaving out the others"
        case "guideLayout": "Lays out guide lines over the page as margins, columns and rows"
        case "removeGuides": "Removes every guide line from the page"
        default: nil
        }
    }
}

private extension MenuAction {
    var use: LocalizedStringResource {
        switch self {
        case .cut: "Cuts the selection and puts it on the clipboard"
        case .copy: "Copies the selection to the clipboard"
        case .paste: "Pastes the clipboard contents onto the active layer"
        case .delete: "Deletes the selected objects"
        case .duplicate: "Makes a copy of the selection, offset from the original"
        case .duplicateInPlace: "Makes a copy of the selection exactly on top of the original"
        case .transformAgain: "Applies the last move, scale or rotation to the selection again"
        case .duplicateTransform: "Duplicates the selection and applies the last transform to the copy"
        case .selectAll: "Selects all objects"
        case .selectLayer: "Selects all objects on the active layer"
        case .selectNone: "Clears the selection"
        case .focus: "Opens a group so that its parts can be selected and edited"
        case .group: "Groups the selected objects so they move and transform together"
        case .ungroup: "Splits a group back into its separate objects"
        case .separate: "Splits groups and compound paths into their loose pieces"
        case .compound: "Joins shapes into one path so that their outlines act as one object"
        case .releaseCompound: "Splits a compound path back into separate shapes"
        case .mask: "Uses the topmost object as a mask for the objects beneath it"
        case .releaseMask: "Removes the mask and keeps the masked objects"
        case .flatten: "Turns mirrors, repeats and pattern fills into ordinary editable shapes"
        case .releaseCopies: "Removes the copies of a mirror or repeat and keeps the originals"
        case .forward: "Moves the selection up one step in the stacking order"
        case .front: "Moves the selection to the top of the stacking order"
        case .backward: "Moves the selection down one step in the stacking order"
        case .back: "Moves the selection to the bottom of the stacking order"
        case .alignLeft: "Aligns the selected objects to their left edge"
        case .alignCenter: "Aligns the selected objects to their horizontal center"
        case .alignRight: "Aligns the selected objects to their right edge"
        case .alignTop: "Aligns the selected objects to their top edge"
        case .alignMiddle: "Aligns the selected objects to their vertical center"
        case .alignBottom: "Aligns the selected objects to their bottom edge"
        case .distributeH: "Spaces the selected objects evenly from left to right"
        case .distributeV: "Spaces the selected objects evenly from top to bottom"
        case .flipH: "Mirrors the selection from left to right"
        case .flipV: "Mirrors the selection from top to bottom"
        case .smoothAnchors: "Turns the picked points into smooth curve points"
        case .cornerAnchors: "Turns the picked points into sharp corner points"
        case .connectAnchors: "Joins two picked path ends with a line, without moving them"
        case .mergeAnchors: "Merges the picked points into a single point"
        case .splitAtAnchor: "Splits a path into separate parts at the picked points"
        case .insertAnchor: "Adds a point halfway along each picked segment"
        case .deleteAnchors: "Deletes the picked points and reshapes the path around them"
        case .selectAllAnchors: "Selects every point of the selected paths"
        case .addAnchors: "Adds a point halfway between each pair of neighboring points"
        case .simplify: "Reduces the number of points on a path and keeps its shape"
        case .join: "Joins open path ends, or closes a single open path"
        case .reverse: "Reverses the direction of a path, swapping its start and end"
        case .outlineStroke: "Turns the stroke of a shape into a filled shape you can edit"
        case .traceImage: "Turns a picture into editable shapes"
        case .unite: "Merges overlapping shapes into a single shape"
        case .subtract: "Cuts the front shape out of the shapes behind it"
        case .intersect: "Keeps only the area where all selected shapes overlap"
        case .exclude: "Keeps only the areas covered by exactly one of the shapes"
        case .cutShapes: "Slices the shapes below with the front path"
        case .textOnPath: "Sets the selected text along the path you pick next"
        case .editText: "Opens the selected text for editing"
        case .outlines: "Converts the text into editable outlines"
        case .resetText: "Resets the text's transform to its original size and angle"
        case .expandEffects: "Writes effects and linked mirrors or repeats into real objects for good"
        case .copyEffects: "Copies the effects of the selected object"
        case .pasteEffects: "Applies the copied effects to the selected objects"
        case .clearEffects: "Removes all effects from the selected objects"
        case .blendStack: "Blends fill colors evenly across three or more objects, back to front"
        case .blendH: "Blends fill colors evenly across objects from left to right"
        case .blendV: "Blends fill colors evenly across objects from top to bottom"
        case .desaturate: "Removes the color from the selection, leaving grays"
        case .invert: "Replaces every color in the selection with its opposite"
        case .hueSaturation: "Opens a sheet to shift the hue and saturation of the colors"
        case .colorBalance: "Opens a sheet to shift the color balance of the selection"
        }
    }
}

private func keys(_ key: KeyEquivalent, _ modifiers: EventModifiers = .command) -> KeyboardShortcut {
    KeyboardShortcut(key, modifiers: modifiers)
}

@MainActor
enum CommandRegistry {
    static let history = [
        AppCommand("undo", "Undo", "arrow.uturn.backward", shortcut: keys("z"),
                   isEnabled: { model in model.observe { $0.canUndo } }, perform: { $0.editor.undo() }),
        AppCommand("redo", "Redo", "arrow.uturn.forward", shortcut: keys("z", [.command, .shift]),
                   isEnabled: { model in model.observe { $0.canRedo } }, perform: { $0.editor.redo() }),
    ]

    static let pasteboard = make([.cut, .copy, .paste, .delete])
    static let duplication = make([.duplicate, .duplicateInPlace, .transformAgain, .duplicateTransform])
    static let selection = make([.selectAll, .selectLayer, .selectNone])
    static let object = make([.focus, .group, .ungroup, .separate, .compound, .releaseCompound, .mask, .releaseMask,
                              .flatten, .releaseCopies, .traceImage])
    static let effects = make([.copyEffects, .pasteEffects, .expandEffects, .clearEffects])
    static let stacking = make([.forward, .front, .backward, .back])
    static let alignment = make([.alignLeft, .alignCenter, .alignRight, .alignTop, .alignMiddle, .alignBottom])
    static let distribution = make([.distributeH, .distributeV, .flipH, .flipV])
    static let path = make([.smoothAnchors, .cornerAnchors, .connectAnchors, .mergeAnchors, .splitAtAnchor,
                            .insertAnchor, .deleteAnchors, .selectAllAnchors, .simplify, .addAnchors, .join, .reverse,
                            .outlineStroke])
    static let booleans = make([.unite, .subtract, .intersect, .exclude, .cutShapes])
    static let text = make([.textOnPath, .editText, .outlines, .resetText])
    static let color = make([.blendStack, .blendH, .blendV, .desaturate, .invert, .hueSaturation, .colorBalance])

    static func make(_ actions: [MenuAction]) -> [AppCommand] {
        actions.map(command)
    }

    /// The name, symbol and shortcut of an action. The switch is exhaustive, so
    /// that a new action cannot go without them.
    static func command(_ action: MenuAction) -> AppCommand {
        switch action {
        case .cut: AppCommand(action, "Cut", "scissors", shortcut: keys("x")) { $0.cut() }
        case .copy: AppCommand(action, "Copy", "doc.on.doc", shortcut: keys("c")) { $0.copy() }
        case .paste: AppCommand(action, "Paste", "doc.on.clipboard", shortcut: keys("v")) { $0.paste() }
        case .delete: AppCommand(action, "Delete", "trash")
        case .duplicate: AppCommand(action, "Duplicate", "plus.square.on.square", shortcut: keys("d"))
        case .duplicateInPlace: AppCommand(action, "Duplicate in Place", "square.on.square")
        case .transformAgain: AppCommand(action, "Transform Again", "repeat", shortcut: keys("d", [.command, .shift]))
        case .duplicateTransform: AppCommand(action, "Duplicate Again", "repeat.circle",
                                             shortcut: keys("d", [.command, .option]))
        case .selectAll: AppCommand(action, "Select All", "checkmark.circle", shortcut: keys("a"))
        case .selectLayer: AppCommand(action, "Select All on Layer", "square.stack.3d.up",
                                      shortcut: keys("a", [.command, .option]))
        case .selectNone: AppCommand(action, "Select None", "circle.dashed", shortcut: keys("a", [.command, .shift]))
        case .focus: AppCommand(action, "Edit Parts", "viewfinder")
        case .group: AppCommand(action, "Group", "square.on.square.squareshape.controlhandles", shortcut: keys("g"))
        case .ungroup: AppCommand(action, "Ungroup", "square.on.square.dashed", shortcut: keys("g", [.command, .shift]))
        case .separate: AppCommand(action, "Separate Parts", "square.split.2x2")
        case .compound: AppCommand(action, "Make Compound Path", "circle.circle", shortcut: keys("8"))
        case .releaseCompound: AppCommand(action, "Release Compound Path", "circle.dashed.inset.filled",
                                          shortcut: keys("8", [.command, .option]))
        case .mask: AppCommand(action, "Make Mask", "theatermasks", shortcut: keys("7"))
        case .releaseMask: AppCommand(action, "Release Mask", "theatermasks.fill",
                                      shortcut: keys("7", [.command, .option]))
        case .flatten: AppCommand(action, "Flatten", "square.on.square.dashed")
        case .releaseCopies: AppCommand(action, "Release Copies", "xmark.square")
        case .copyEffects: AppCommand(action, "Copy Effects", "doc.on.doc")
        case .pasteEffects: AppCommand(action, "Paste Effects", "doc.on.clipboard")
        case .expandEffects: AppCommand(action, "Apply Effects", "checkmark.circle")
        case .clearEffects: AppCommand(action, "Clear Effects", "xmark.square")
        case .forward: AppCommand(action, "Bring Forward", "square.2.layers.3d.top.filled", shortcut: keys("]"))
        case .front: AppCommand(action, "Bring to Front", "square.3.layers.3d.top.filled",
                                shortcut: keys("]", [.command, .shift]))
        case .backward: AppCommand(action, "Send Backward", "square.2.layers.3d.bottom.filled", shortcut: keys("["))
        case .back: AppCommand(action, "Send to Back", "square.3.layers.3d.bottom.filled",
                               shortcut: keys("[", [.command, .shift]))
        case .alignLeft: AppCommand(action, "Align Left", "align.horizontal.left")
        case .alignCenter: AppCommand(action, "Align Center", "align.horizontal.center")
        case .alignRight: AppCommand(action, "Align Right", "align.horizontal.right")
        case .alignTop: AppCommand(action, "Align Top", "align.vertical.top")
        case .alignMiddle: AppCommand(action, "Align Middle", "align.vertical.center")
        case .alignBottom: AppCommand(action, "Align Bottom", "align.vertical.bottom")
        case .distributeH: AppCommand(action, "Space Horizontally", "distribute.horizontal.center")
        case .distributeV: AppCommand(action, "Space Vertically", "distribute.vertical.center")
        case .flipH: AppCommand(action, "Flip Horizontally", "arrow.left.and.right.righttriangle.left.righttriangle.right")
        case .flipV: AppCommand(action, "Flip Vertically", "arrow.up.and.down.righttriangle.up.righttriangle.down")
        case .smoothAnchors: AppCommand(action, "Make Curve", "point.topleft.down.curvedto.point.bottomright.up")
        case .cornerAnchors: AppCommand(action, "Make Corner", "chevron.up")
        case .connectAnchors: AppCommand(action, "Connect", "link")
        case .mergeAnchors: AppCommand(action, "Merge Points", "arrow.triangle.merge")
        case .splitAtAnchor: AppCommand(action, "Split at Point", "scissors")
        case .insertAnchor: AppCommand(action, "Add Point", "plus")
        case .deleteAnchors: AppCommand(action, "Delete Points", "minus.circle")
        case .selectAllAnchors: AppCommand(action, "Select All Points", "circle.grid.2x2")
        case .simplify: AppCommand(action, "Simplify Path", "scribble.variable")
        case .traceImage: AppCommand(action, "Trace Image", "pencil.and.outline")
        case .addAnchors: AppCommand(action, "Subdivide", "plus.circle")
        case .join: AppCommand(action, "Join Paths", "link", shortcut: keys("j"))
        case .reverse: AppCommand(action, "Reverse Path", "arrow.left.arrow.right")
        case .outlineStroke: AppCommand(action, "Stroke to Shape", "circle.dotted.circle")
        case .unite: AppCommand(action, "Unite", "square.fill.on.square.fill")
        case .subtract: AppCommand(action, "Subtract Front", "square.fill.on.square")
        case .intersect: AppCommand(action, "Intersect", "square.on.square.intersection.dashed")
        case .exclude: AppCommand(action, "Exclude", "square.on.square")
        case .cutShapes: AppCommand(action, "Cut with Path", "square.split.diagonal")
        case .textOnPath: AppCommand(action, "Place Text on Path", "point.topleft.down.to.point.bottomright.curvepath")
        case .editText: AppCommand(action, "Edit Text", "character.cursor.ibeam")
        case .outlines: AppCommand(action, "Create Outlines", "character.textbox")
        case .resetText: AppCommand(action, "Reset Text Transform", "arrow.counterclockwise")
        case .blendStack: AppCommand(action, "Blend Back to Front", "square.stack.3d.down.right")
        case .blendH: AppCommand(action, "Blend Horizontally", "rectangle.split.3x1")
        case .blendV: AppCommand(action, "Blend Vertically", "rectangle.split.1x2")
        case .desaturate: AppCommand(action, "Desaturate", "drop.halffull")
        case .invert: AppCommand(action, "Invert Colors", "circle.lefthalf.filled")
        case .hueSaturation: AppCommand(action, "Adjust Hue and Saturation…", "slider.horizontal.3") {
            $0.sheet = .hueSaturation
        }
        case .colorBalance: AppCommand(action, "Adjust Color Balance…", "dial.medium") { $0.sheet = .colorBalance }
        }
    }

    private static func toggle(_ id: String, _ title: LocalizedStringResource, _ symbol: String,
                               _ path: WritableKeyPath<DrawingSettings, Bool> & Sendable,
                               shortcut: KeyboardShortcut? = nil) -> AppCommand {
        var command = AppCommand(id, title, symbol, shortcut: shortcut) { model in
            model.editor.updateSettings { $0[keyPath: path].toggle() }
        }
        command.isOn = { model in model.observe { $0.drawing.settings[keyPath: path] } }
        return command
    }

    static let view = [
        AppCommand("zoomIn", "Zoom In", "plus.magnifyingglass", shortcut: keys("="), perform: { $0.zoomIn() }),
        AppCommand("zoomOut", "Zoom Out", "minus.magnifyingglass", shortcut: keys("-"), perform: { $0.zoomOut() }),
        AppCommand("zoomFit", "Zoom to Fit", "arrow.up.left.and.down.right.magnifyingglass", shortcut: keys("0"),
                   perform: { $0.canvas.zoomToFit() }),
        AppCommand("zoomActual", "Actual Size", "1.magnifyingglass", shortcut: keys("1"),
                   perform: { $0.canvas.zoomToActualSize() }),
    ]

    static let viewOptions = [
        toggle("outline", "Outline Mode", "square.dashed", \.outlineMode, shortcut: keys("y")),
        toggle("grid", "Show Grid", "grid", \.showGrid, shortcut: keys("'")),
        toggle("rulers", "Show Rulers", "ruler", \.rulersVisible, shortcut: keys("r")),
        toggle("showGuides", "Show Guides", "line.3.horizontal", \.showsGuides, shortcut: keys(";")),
        toggle("snapGrid", "Snap to Grid", "squareshape.split.3x3", \.snapToGrid, shortcut: keys("'", [.command, .shift])),
        toggle("snapPoints", "Snap to Points", "smallcircle.filled.circle", \.snapToPoints),
        toggle("snapEdges", "Snap to Edges", "square.leftthird.inset.filled", \.snapToEdges),
        toggle("guides", "Dynamic Guides", "squareshape.dashed.squareshape", \.dynamicGuides, shortcut: keys("u")),
        toggle("isolate", "Isolate Active Layer", "square.3.layers.3d.middle.filled", \.isolateActiveLayer),
    ]

    static let guides = [
        AppCommand("guideLayout", "Guide Layout…", "squareshape.split.2x2.dotted",
                   isEnabled: { model in model.observe { $0.canLayOutGuides } }, perform: { $0.editor.beginGuideLayout() }),
        AppCommand("removeGuides", "Remove All Guides", "trash",
                   isEnabled: { model in model.observe { $0.canRemoveGuides } }, perform: { $0.editor.removeGuides() }),
    ]

    /// Every command, for checks such as shortcut clashes.
    static var all: [AppCommand] {
        history + pasteboard + duplication + selection + object + effects + stacking + alignment + distribution
            + path + booleans + text + color + view + viewOptions + guides
    }
}
