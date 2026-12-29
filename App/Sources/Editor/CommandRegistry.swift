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
    let isEnabled: @MainActor (EditorModel) -> Bool
    let perform: @MainActor (EditorModel) -> Void

    /// A command the editor knows how to validate and run.
    init(_ id: String, _ title: LocalizedStringResource, _ symbol: String, _ command: Command,
         shortcut: KeyboardShortcut? = nil) {
        self.id = id
        self.title = title
        self.symbol = symbol
        self.shortcut = shortcut
        isEnabled = { model in model.observe { $0.canPerform(command) } }
        perform = { $0.perform(command) }
    }

    init(_ id: String, _ title: LocalizedStringResource, _ symbol: String, shortcut: KeyboardShortcut? = nil,
         isEnabled: @escaping @MainActor (EditorModel) -> Bool = { _ in true },
         perform: @escaping @MainActor (EditorModel) -> Void) {
        self.id = id
        self.title = title
        self.symbol = symbol
        self.shortcut = shortcut
        self.isEnabled = isEnabled
        self.perform = perform
    }
}

private func command(_ key: KeyEquivalent, _ modifiers: EventModifiers = .command) -> KeyboardShortcut {
    KeyboardShortcut(key, modifiers: modifiers)
}

@MainActor
enum CommandRegistry {
    static let history = [
        AppCommand("undo", "Undo", "arrow.uturn.backward", shortcut: command("z"),
                   isEnabled: { model in model.observe { $0.canUndo } }, perform: { $0.editor.undo() }),
        AppCommand("redo", "Redo", "arrow.uturn.forward", shortcut: command("z", [.command, .shift]),
                   isEnabled: { model in model.observe { $0.canRedo } }, perform: { $0.editor.redo() }),
    ]

    static let pasteboard = [
        AppCommand("cut", "Cut", "scissors", shortcut: command("x"),
                   isEnabled: { model in model.observe { !$0.selection.isEmpty } }, perform: { $0.cut() }),
        AppCommand("copy", "Copy", "doc.on.doc", shortcut: command("c"),
                   isEnabled: { model in model.observe { !$0.selection.isEmpty } }, perform: { $0.copy() }),
        AppCommand("paste", "Paste", "doc.on.clipboard", shortcut: command("v"), perform: { $0.paste() }),
        AppCommand("delete", "Delete", "trash", .delete),
    ]

    static let duplication = [
        AppCommand("duplicate", "Duplicate", "plus.square.on.square", .duplicate, shortcut: command("d", [.command, .shift])),
        AppCommand("duplicateInPlace", "Duplicate in Place", "square.on.square", .duplicateInPlace),
        AppCommand("transformAgain", "Transform Again", "repeat", .transformAgain, shortcut: command("d")),
        AppCommand("duplicateTransform", "Duplicate and Transform Again", "repeat.circle", .duplicateAndTransformAgain,
                   shortcut: command("d", [.command, .option])),
    ]

    static let selection = [
        AppCommand("selectAll", "Select All", "checkmark.circle", .selectAll, shortcut: command("a")),
        AppCommand("selectLayer", "Select All on Layer", "square.stack.3d.up", .selectAllOnActiveLayer,
                   shortcut: command("a", [.command, .option])),
        AppCommand("selectNone", "Select None", "circle.dashed", .selectNone, shortcut: command("a", [.command, .shift])),
    ]

    static let object = [
        AppCommand("group", "Group", "square.on.square.squareshape.controlhandles", .group, shortcut: command("g")),
        AppCommand("ungroup", "Ungroup", "square.on.square.dashed", .ungroup, shortcut: command("g", [.command, .shift])),
        AppCommand("compound", "Make Compound Path", "circle.circle", .makeCompoundPath, shortcut: command("8")),
        AppCommand("releaseCompound", "Release Compound Path", "circle.dashed.inset.filled", .releaseCompoundPath,
                   shortcut: command("8", [.command, .option])),
        AppCommand("mask", "Make Mask", "theatermasks", .makeMask, shortcut: command("7")),
        AppCommand("releaseMask", "Release Mask", "theatermasks.fill", .releaseMask, shortcut: command("7", [.command, .option])),
        AppCommand("expand", "Expand", "square.on.square.dashed", .expand),
        AppCommand("releaseCopies", "Release Copies", "xmark.square", .releaseCopies),
    ]

    static let stacking = [
        AppCommand("forward", "Bring Forward", "square.2.layers.3d.top.filled", .bringForward, shortcut: command("]")),
        AppCommand("front", "Bring to Front", "square.3.layers.3d.top.filled", .bringToFront, shortcut: command("]", [.command, .shift])),
        AppCommand("backward", "Send Backward", "square.2.layers.3d.bottom.filled", .sendBackward, shortcut: command("[")),
        AppCommand("back", "Send to Back", "square.3.layers.3d.bottom.filled", .sendToBack, shortcut: command("[", [.command, .shift])),
    ]

    static let alignment = [
        AppCommand("alignLeft", "Align Left", "align.horizontal.left", .align(.left)),
        AppCommand("alignCenter", "Align Center", "align.horizontal.center", .align(.center)),
        AppCommand("alignRight", "Align Right", "align.horizontal.right", .align(.right)),
        AppCommand("alignTop", "Align Top", "align.vertical.top", .align(.top)),
        AppCommand("alignMiddle", "Align Middle", "align.vertical.center", .align(.middle)),
        AppCommand("alignBottom", "Align Bottom", "align.vertical.bottom", .align(.bottom)),
    ]

    static let distribution = [
        AppCommand("distributeH", "Distribute Horizontally", "distribute.horizontal.center", .distribute(.horizontal)),
        AppCommand("distributeV", "Distribute Vertically", "distribute.vertical.center", .distribute(.vertical)),
        AppCommand("flipH", "Flip Horizontally", "arrow.left.and.right.righttriangle.left.righttriangle.right", .flip(.horizontal)),
        AppCommand("flipV", "Flip Vertically", "arrow.up.and.down.righttriangle.up.righttriangle.down", .flip(.vertical)),
    ]

    static let path = [
        AppCommand("addAnchors", "Add Anchors", "plus.circle", .addAnchors),
        AppCommand("deleteAnchors", "Delete Anchors", "minus.circle", .deleteAnchors),
        AppCommand("smoothAnchors", "Make Curve", "point.topleft.down.curvedto.point.bottomright.up", .smoothAnchors),
        AppCommand("cornerAnchors", "Make Corner", "chevron.up", .cornerAnchors),
        AppCommand("insertAnchor", "Add Point After", "plus", .insertAnchor),
        AppCommand("splitAtAnchor", "Split at Point", "scissors", .splitAtAnchor),
        AppCommand("join", "Join Paths", "link", .joinPaths, shortcut: command("j")),
        AppCommand("reverse", "Reverse Path Direction", "arrow.left.arrow.right", .reversePathDirection),
        AppCommand("outlineStroke", "Stroke to Shape", "circle.dotted.circle", .outlineStroke),
    ]

    static let booleans = [
        AppCommand("unite", "Unite", "square.fill.on.square.fill", .combine(.union)),
        AppCommand("intersect", "Intersect", "square.on.square.intersection.dashed", .combine(.intersection)),
        AppCommand("subtract", "Subtract Front", "square.fill.on.square", .combine(.subtract)),
        AppCommand("exclude", "Exclude", "square.on.square", .combine(.exclude)),
        AppCommand("cutShapes", "Cut with Path", "square.split.diagonal", .cutWithFront),
    ]

    static let text = [
        AppCommand("textOnPath", "Place Text on Path", "point.topleft.down.to.point.bottomright.curvepath",
                   isEnabled: { model in model.observe { $0.canPlaceTextOnPath } },
                   perform: { $0.editor.requestTextOnPath() }),
        AppCommand("outlines", "Create Outlines", "character.textbox", .createTextOutlines),
        AppCommand("resetText", "Reset Text Transform", "arrow.counterclockwise", .resetTextTransform),
        AppCommand("editText", "Edit Text", "character.cursor.ibeam",
                   isEnabled: { model in model.observe { $0.singleSelection?.hasEditableText == true } },
                   perform: { if let id = $0.editor.singleSelection?.id { $0.editor.beginTextEditing(id) } }),
    ]

    static let color = [
        AppCommand("blendStack", "Blend Back to Front", "square.stack.3d.down.right", .blendColors(.backToFront)),
        AppCommand("blendH", "Blend Horizontally", "rectangle.split.3x1", .blendColors(.horizontal)),
        AppCommand("blendV", "Blend Vertically", "rectangle.split.1x2", .blendColors(.vertical)),
        AppCommand("desaturate", "Desaturate", "drop.halffull", .desaturate),
        AppCommand("invert", "Invert Colors", "circle.lefthalf.filled", .invertColors),
        AppCommand("hueSaturation", "Adjust Hue and Saturation…", "slider.horizontal.3",
                   isEnabled: { model in model.observe { !$0.selection.isEmpty } }, perform: { $0.sheet = .hueSaturation }),
        AppCommand("colorBalance", "Adjust Color Balance…", "dial.medium",
                   isEnabled: { model in model.observe { !$0.selection.isEmpty } }, perform: { $0.sheet = .colorBalance }),
    ]

    private static func toggle(_ id: String, _ title: LocalizedStringResource, _ symbol: String,
                               _ path: WritableKeyPath<DrawingSettings, Bool> & Sendable,
                               shortcut: KeyboardShortcut? = nil) -> AppCommand {
        AppCommand(id, title, symbol, shortcut: shortcut) { model in
            model.editor.updateSettings { $0[keyPath: path].toggle() }
        }
    }

    static let view = [
        AppCommand("zoomIn", "Zoom In", "plus.magnifyingglass", shortcut: command("="), perform: { $0.zoomIn() }),
        AppCommand("zoomOut", "Zoom Out", "minus.magnifyingglass", shortcut: command("-"), perform: { $0.zoomOut() }),
        AppCommand("zoomFit", "Zoom to Fit", "arrow.up.left.and.down.right.magnifyingglass", shortcut: command("0"),
                   perform: { $0.canvas.zoomToFit() }),
        AppCommand("zoomActual", "Actual Size", "1.magnifyingglass", shortcut: command("1"),
                   perform: { $0.canvas.zoomToActualSize() }),
    ]

    static let viewOptions = [
        toggle("outline", "Outline Mode", "square.dashed", \.outlineMode, shortcut: command("y")),
        toggle("grid", "Show Grid", "grid", \.showGrid, shortcut: command("'")),
        toggle("rulers", "Show Rulers", "ruler", \.rulersVisible, shortcut: command("r")),
        toggle("snapGrid", "Snap to Grid", "squareshape.split.3x3", \.snapToGrid, shortcut: command("'", [.command, .shift])),
        toggle("snapPoints", "Snap to Points", "smallcircle.filled.circle", \.snapToPoints),
        toggle("snapEdges", "Snap to Edges", "square.leftthird.inset.filled", \.snapToEdges),
        toggle("guides", "Dynamic Guides", "squareshape.dashed.squareshape", \.dynamicGuides, shortcut: command("u")),
        toggle("isolate", "Isolate Active Layer", "square.3.layers.3d.middle.filled", \.isolateActiveLayer),
    ]

    /// Every command, for checks such as shortcut clashes.
    static var all: [AppCommand] {
        history + pasteboard + duplication + selection + object + stacking + alignment + distribution
            + path + booleans + text + color + view + viewOptions
    }
}
