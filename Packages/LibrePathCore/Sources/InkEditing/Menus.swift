import Foundation

/// Every action a bar or menu can offer. The app gives each a name and a
/// symbol; which menu holds it, and when it shows, is settled here.
public enum MenuAction: String, Hashable, Sendable, CaseIterable {
    case cut, copy, paste, delete
    case duplicate, duplicateInPlace, transformAgain, duplicateTransform
    case selectAll, selectLayer, selectNone
    case focus, group, ungroup, separate, compound, releaseCompound, mask, releaseMask, flatten, releaseCopies
    case forward, front, backward, back
    case alignLeft, alignCenter, alignRight, alignTop, alignMiddle, alignBottom
    case distributeH, distributeV, flipH, flipV
    case smoothAnchors, cornerAnchors, connectAnchors, mergeAnchors, splitAtAnchor, insertAnchor, deleteAnchors
    case selectAllAnchors, addAnchors, simplify, join, reverse, outlineStroke
    case traceImage
    case unite, subtract, intersect, exclude, cutShapes
    case textOnPath, editText, outlines, resetText
    case expandEffects, copyEffects, pasteEffects, clearEffects
    case blendStack, blendH, blendV, desaturate, invert, hueSaturation, colorBalance

    /// The editor command behind the action, where there is one.
    public var command: Command? {
        switch self {
        case .cut, .copy, .paste, .textOnPath, .editText, .hueSaturation, .colorBalance: nil
        case .focus: nil
        case .delete: .delete
        case .duplicate: .duplicate
        case .duplicateInPlace: .duplicateInPlace
        case .transformAgain: .transformAgain
        case .duplicateTransform: .duplicateAndTransformAgain
        case .selectAll: .selectAll
        case .selectLayer: .selectAllOnActiveLayer
        case .selectNone: .selectNone
        case .group: .group
        case .ungroup: .ungroup
        case .compound: .makeCompoundPath
        case .releaseCompound: .releaseCompoundPath
        case .separate: .separateParts
        case .mask: .makeMask
        case .releaseMask: .releaseMask
        case .flatten: .flatten
        case .releaseCopies: .releaseCopies
        case .expandEffects: .expandEffects
        case .copyEffects: .copyEffects
        case .pasteEffects: .pasteEffects
        case .clearEffects: .clearEffects
        case .forward: .bringForward
        case .front: .bringToFront
        case .backward: .sendBackward
        case .back: .sendToBack
        case .alignLeft: .align(.left)
        case .alignCenter: .align(.center)
        case .alignRight: .align(.right)
        case .alignTop: .align(.top)
        case .alignMiddle: .align(.middle)
        case .alignBottom: .align(.bottom)
        case .distributeH: .distribute(.horizontal)
        case .distributeV: .distribute(.vertical)
        case .flipH: .flip(.horizontal)
        case .flipV: .flip(.vertical)
        case .smoothAnchors: .smoothAnchors
        case .cornerAnchors: .cornerAnchors
        case .connectAnchors: .connectAnchors
        case .mergeAnchors: .mergeAnchors
        case .splitAtAnchor: .splitAtAnchor
        case .insertAnchor: .insertAnchor
        case .deleteAnchors: .deleteAnchors
        case .selectAllAnchors: .selectAllAnchors
        case .addAnchors: .addAnchors
        case .simplify: .simplifyPath
        case .join: .joinPaths
        case .reverse: .reversePathDirection
        case .outlineStroke: .outlineStroke
        case .traceImage: .traceImage
        case .unite: .combine(.union)
        case .subtract: .combine(.subtract)
        case .intersect: .combine(.intersection)
        case .exclude: .combine(.exclude)
        case .cutShapes: .cutWithFront
        case .outlines: .createTextOutlines
        case .resetText: .resetTextTransform
        case .blendStack: .blendColors(.backToFront)
        case .blendH: .blendColors(.horizontal)
        case .blendV: .blendColors(.vertical)
        case .desaturate: .desaturate
        case .invert: .invertColors
        }
    }

    /// Actions the editor cannot carry out on its own: they need the system's
    /// pasteboard or a sheet of the app's.
    public var isHandledByApp: Bool {
        switch self {
        case .cut, .copy, .paste, .hueSaturation, .colorBalance: true
        default: false
        }
    }
}

/// The bars and menus, and what each one holds.
public enum ActionMenu: String, Hashable, Sendable, CaseIterable {
    /// The bar over selected objects, over paths taken with the point pointer,
    /// and over picked points.
    case objectBar, pathBar, pointBar
    /// What hangs off those bars.
    case arrange, more, path, text, color, effects, pointArrange, pointMore
    /// The navigation bar's menus, and the right click on the Mac.
    case overflow, add, context

    public var sections: [[MenuAction]] {
        let stacking: [MenuAction] = [.forward, .front, .backward, .back]
        let alignment: [MenuAction] = [.alignLeft, .alignCenter, .alignRight, .alignTop, .alignMiddle, .alignBottom]
        let objects: [MenuAction] = [.focus, .group, .ungroup, .separate, .compound, .releaseCompound, .mask, .releaseMask,
                                     .flatten, .releaseCopies]
        let paths: [MenuAction] = [.simplify, .addAnchors, .join, .reverse, .outlineStroke]
        let effects: [MenuAction] = [.copyEffects, .pasteEffects, .expandEffects, .clearEffects]
        return switch self {
        case .objectBar:
            [[.traceImage], [.unite, .subtract, .intersect, .exclude, .cutShapes], [.textOnPath],
             [.copy, .paste, .duplicate, .delete], [.focus, .group, .ungroup, .separate]]
        case .pathBar:
            [[.selectAllAnchors], paths, [.delete]]
        case .pointBar:
            [[.smoothAnchors, .cornerAnchors], [.connectAnchors, .mergeAnchors, .splitAtAnchor, .insertAnchor],
             [.deleteAnchors]]
        case .arrange:
            [stacking, alignment, [.distributeH, .distributeV, .flipH, .flipV]]
        case .more:
            [[.cut], [.duplicateInPlace, .transformAgain, .duplicateTransform], Array(objects.dropFirst(4))]
        case .path:
            [paths]
        case .text:
            [[.editText, .outlines, .resetText]]
        case .color:
            [[.blendStack, .blendH, .blendV], [.desaturate, .invert, .hueSaturation, .colorBalance]]
        case .effects:
            [effects]
        case .pointArrange:
            [alignment, [.distributeH, .distributeV], [.flipH, .flipV]]
        case .pointMore:
            [[.selectAllAnchors], [.simplify, .addAnchors, .reverse]]
        case .overflow:
            [[.selectAll, .selectLayer, .selectNone]]
        case .add:
            [[.paste]]
        case .context:
            [[.editText], [.cut, .copy, .paste, .duplicate, .delete], objects, [.traceImage]]
        }
    }

    public var submenus: [ActionMenu] {
        switch self {
        case .objectBar: [.arrange, .more]
        case .more: [.path, .text, .effects, .color]
        case .pointBar: [.pointArrange, .pointMore]
        default: []
        }
    }

    /// Everything the menu leads to, submenus included.
    public var allActions: [MenuAction] {
        sections.flatMap { $0 } + submenus.flatMap(\.allActions)
    }
}

extension Editor {
    /// The bar that belongs to what is selected, if anything is.
    public var actionBar: ActionMenu? {
        // What is being set up in the bar comes first.
        if simplifySession != nil || shapeBuilder != nil || traceSession != nil { return nil }
        if !selection.nodes.isEmpty { return .pointBar }
        if displayedSelection.isEmpty { return nil }
        let hasPaths = selectedElements.contains { !$0.contours.isEmpty }
        return tool == .directSelect && hasPaths ? .pathBar : .objectBar
    }

    /// Whether the action would do something now.
    public func isAvailable(_ action: MenuAction) -> Bool {
        if let command = action.command { return canPerform(command) }
        return switch action {
        case .paste: true
        case .focus: canFocus
        case .textOnPath: canPlaceTextOnPath
        case .editText: selection.count == 1 && selectedElements.first?.hasEditableText == true
        case .hueSaturation, .colorBalance: selectionHasColor
        default: !selection.isEmpty
        }
    }

    /// Whether a menu lists the action. Only what would do something is listed,
    /// apart from the two kinds of point, which also say what the points are.
    public func isListed(_ action: MenuAction) -> Bool {
        switch action {
        case .smoothAnchors, .cornerAnchors: !selection.nodes.isEmpty
        default: isAvailable(action)
        }
    }

    /// What `menu` shows now, section by section.
    public func sections(of menu: ActionMenu) -> [[MenuAction]] {
        menu.sections.map { $0.filter(isListed) }.filter { !$0.isEmpty }
    }

    /// Whether there is anything at all behind `menu`.
    public func offers(_ menu: ActionMenu) -> Bool {
        menu.allActions.contains(where: isListed)
    }

    /// Carries out an action that needs nothing from the app.
    public func run(_ action: MenuAction) {
        if let command = action.command {
            perform(command)
        } else if action == .textOnPath {
            requestTextOnPath()
        } else if action == .focus {
            focusOnSelection()
        } else if action == .editText, isAvailable(.editText), let id = selection.elements.first {
            beginTextEditing(id)
        }
    }
}

/// A setting a tool shows next to the canvas.
public enum ToolSetting: String, Hashable, Sendable, CaseIterable {
    case cornerRadius, polygonSides, starPoints, starInnerRatio, spiralDecay, eraserSize, smoothing, widthSource, thinEnd, widthProfile
}

extension ToolKind {
    /// Tools that share one button.
    public static let groups: [[ToolKind]] = [
        [.select, .lassoSelect, .lineSelect],
        [.directSelect],
        [.pen, .addAnchor],
        [.freehand, .closedFreehand],
        [.width],
        [.scissors],
        [.eraser],
        [.rectangle, .oval, .line, .polygon, .star, .spiral],
        [.text],
        [.areaFill],
        [.shapeBuilder],
        [.eyedropper],
        [.scale, .rotate, .warp],
        [.mirror, .repeating],
    ]

    public var settings: [ToolSetting] {
        switch self {
        case .rectangle: [.cornerRadius]
        case .polygon: [.polygonSides]
        case .star: [.starPoints, .starInnerRatio]
        case .spiral: [.spiralDecay]
        case .eraser: [.eraserSize]
        case .freehand, .closedFreehand: [.smoothing, .widthSource, .thinEnd]
        case .width: [.widthProfile]
        default: []
        }
    }
}
