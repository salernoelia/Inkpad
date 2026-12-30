import Foundation
import InkGeometry
import InkModel

public enum AlignmentEdge: String, Hashable, Sendable, CaseIterable {
    case left, center, right, top, middle, bottom
}

public enum Axis: String, Hashable, Sendable, CaseIterable {
    case horizontal, vertical
}

public enum ColorBlendOrder: String, Hashable, Sendable, CaseIterable {
    case backToFront, horizontal, vertical
}

/// Everything a menu, toolbar or keyboard shortcut can ask the editor to do.
public enum Command: Hashable, Sendable {
    case delete
    case duplicate, duplicateInPlace, transformAgain, duplicateAndTransformAgain
    case selectAll, selectAllOnActiveLayer, selectNone
    case group, ungroup
    case makeCompoundPath, releaseCompoundPath
    /// Every loose piece of groups and compound paths as an object of its own.
    case separateParts
    case makeMask, releaseMask
    case bringForward, bringToFront, sendBackward, sendToBack
    case align(AlignmentEdge), distribute(Axis), flip(Axis)
    case nudge(Vec2)
    case addAnchors, deleteAnchors, joinPaths, reversePathDirection, outlineStroke
    /// Opens a session in which outlines are redrawn with fewer anchors.
    case simplifyPath
    case traceImage
    /// These act on the selected anchors rather than on whole objects.
    case smoothAnchors, cornerAnchors, insertAnchor, splitAtAnchor
    case connectAnchors, mergeAnchors, selectAllAnchors
    case combine(BooleanOperation)
    /// The front path slices the closed shapes below it into pieces.
    case cutWithFront
    case placeTextOnPath, createTextOutlines, resetTextTransform
    case blendColors(ColorBlendOrder), desaturate, invertColors
    /// Writes a mirror or repeat out as ordinary objects, or drops its copies.
    case flatten, releaseCopies
    /// Turns effects into plain outlines, moves them between objects or drops them.
    case expandEffects, copyEffects, pasteEffects, clearEffects
}

extension Editor {
    public static let duplicateOffset = 10.0

    public func canPerform(_ command: Command) -> Bool {
        let selected = selectedElements
        let top = selectedTopLevel
        switch command {
        case .delete:
            return !selected.isEmpty
        case .duplicate, .duplicateInPlace, .duplicateAndTransformAgain, .bringForward, .bringToFront,
             .sendBackward, .sendToBack:
            return !top.isEmpty
        case .transformAgain:
            return !top.isEmpty && !lastTransform.isIdentity
        case .selectAll:
            return editableLayers.contains { !$0.elements.isEmpty }
        case .selectAllOnActiveLayer:
            return drawing.activeLayer.isEditable && !drawing.activeLayer.elements.isEmpty
        case .selectNone:
            return !selection.isEmpty
        case .group:
            return top.count > 1
        case .ungroup:
            return selected.contains(where: \.isGroup)
        case .makeCompoundPath:
            return top.filter(isShape).count > 1
        case .releaseCompoundPath:
            return selected.contains { if case .compoundPath = $0.content { true } else { false } }
        case .separateParts:
            return selected.contains { $0.isGroup || ($0.contours.count > 1 && $0.style?.masked == nil) }
        case .makeMask:
            guard top.count > 1, let mask = top.last else { return false }
            return isShape(mask) && mask.style?.masked == nil
        case .releaseMask:
            return selected.contains { $0.style?.masked != nil }
        // With points picked these are about the points and nothing else.
        case .align:
            return selection.nodes.isEmpty ? top.count > 1 : selection.nodes.count > 1
        case .distribute:
            return selection.nodes.isEmpty ? top.count > 2 : selection.nodes.count > 2
        case .flip:
            return selection.nodes.isEmpty ? !top.isEmpty : selection.nodes.count > 1
        case .nudge:
            return !top.isEmpty
        case .selectAllAnchors:
            return tool == .directSelect && selection.nodes.count < allAnchors.count
        case .addAnchors, .reversePathDirection:
            return selected.contains { !$0.contours.isEmpty }
        case .simplifyPath:
            return canSimplify
        case .traceImage:
            return canTrace
        case .deleteAnchors:
            return !selection.nodes.isEmpty
        case .smoothAnchors:
            return selectedNodes.contains { $0.node.isCorner }
        case .cornerAnchors:
            return selectedNodes.contains { $0.node.hasInPoint || $0.node.hasOutPoint }
        case .insertAnchor:
            return canInsertAnchor
        case .splitAtAnchor:
            return canSplitAtAnchors
        case .connectAnchors:
            return canConnectAnchors
        case .mergeAnchors:
            return canMergeAnchors
        case .joinPaths:
            let open = selected.filter { isOpenPath($0) }
            return open.count > 1 || (open.count == 1 && open[0].path!.nodes.count > 2)
        case .outlineStroke:
            return selected.contains { isShape($0) && $0.style?.visibleStroke != nil }
        case .combine:
            return top.filter { isShape($0) || isShapeReplica($0) }.count > 1
        case .cutWithFront:
            return cutParts() != nil
        case .placeTextOnPath:
            return textAndPath() != nil
        case .createTextOutlines, .resetTextTransform:
            return selected.contains(where: \.hasEditableText)
        case .blendColors:
            return selected.filter { $0.style?.fill?.color != nil }.count > 2
        case .desaturate, .invertColors:
            return selectionHasColor
        case .flatten:
            return !selectedReplicas.isEmpty || selected.contains { $0.style?.patternIDs.isEmpty == false }
        case .releaseCopies:
            return !selectedReplicas.isEmpty
        case .expandEffects:
            return !selectedReplicas.isEmpty || selected.contains { $0.effects != nil }
        case .copyEffects, .clearEffects:
            return selected.contains { $0.effects != nil }
        case .pasteEffects:
            return !selected.isEmpty && copiedEffects != nil
        }
    }

    /// Whether anything selected is painted in a color that could be changed,
    /// which a picture is not.
    var selectionHasColor: Bool {
        selectedElements.contains { $0.adjustingColors(scope: .all) { $0.inverted } != $0 }
    }

    private func isShape(_ element: Element) -> Bool {
        switch element.content {
        case .path, .compoundPath: true
        default: false
        }
    }

    /// A mirror or repeat of nothing but shapes, which can stand in for one.
    private func isShapeReplica(_ element: Element) -> Bool {
        guard element.replicator != nil, let children = element.children else { return false }
        return children.allSatisfy(isShape)
    }

    private func isOpenPath(_ element: Element) -> Bool {
        if case .path(let p, _) = element.content { return !p.closed }
        return false
    }

    private func textAndPath() -> (text: Element, path: Element)? {
        let selected = selectedTopLevel
        guard selected.count == 2 else { return nil }
        var text: Element?
        var path: Element?
        for element in selected {
            switch element.content {
            case .text: text = element
            case .path: path = element
            default: return nil
            }
        }
        guard let text, let path else { return nil }
        return (text, path)
    }

    public func perform(_ command: Command) {
        finishPenPath()
        cancelGesture()
        guard canPerform(command) else { return }
        switch command {
        // The delete key is about points when points are picked.
        case .delete: if selection.nodes.isEmpty { deleteSelection() } else { deleteAnchors() }
        case .duplicate: duplicate(by: .translation(Self.duplicateOffset, Self.duplicateOffset), name: "Duplicate")
        case .duplicateInPlace: duplicate(by: .identity, name: "Duplicate in Place")
        case .transformAgain: transformSelection(lastTransform, name: "Transform Again")
        case .duplicateAndTransformAgain: duplicate(by: lastTransform, name: "Duplicate and Transform")
        case .selectAll: select(Set(editableLayers.flatMap(\.elements).map(\.id)))
        case .selectAllOnActiveLayer: leaveFocus(completely: true)
            select(Set(drawing.activeLayer.elements.map(\.id)))
        case .selectNone: select([])
        case .group: group()
        case .ungroup: ungroup()
        case .makeCompoundPath: makeCompoundPath()
        case .releaseCompoundPath: releaseCompoundPath()
        case .separateParts: separateParts()
        case .makeMask: makeMask()
        case .releaseMask: releaseMask()
        case .bringForward: restack("Bring Forward") { Self.step($0, selected: $1, forward: true) }
        case .sendBackward: restack("Send Backward") { Self.step($0, selected: $1, forward: false) }
        case .bringToFront:
            restack("Bring to Front") { elements, ids in
                elements.filter { !ids.contains($0.id) } + elements.filter { ids.contains($0.id) }
            }
        case .sendToBack:
            restack("Send to Back") { elements, ids in
                elements.filter { ids.contains($0.id) } + elements.filter { !ids.contains($0.id) }
            }
        case .align(let edge): align(edge)
        case .distribute(let axis): distribute(axis)
        case .flip(let axis): flip(axis)
        case .nudge(let delta): transformSelection(.translation(delta), name: "Nudge")
        case .addAnchors: addAnchors()
        case .deleteAnchors: deleteAnchors()
        case .joinPaths: joinPaths()
        case .smoothAnchors: convertAnchors(smooth: true)
        case .cornerAnchors: convertAnchors(smooth: false)
        case .insertAnchor: insertAnchor()
        case .splitAtAnchor: splitAtAnchor()
        case .connectAnchors: connectAnchors()
        case .mergeAnchors: mergeAnchors()
        case .selectAllAnchors:
            selection.nodes = allAnchors
            notifySelection()
        case .reversePathDirection: reverseDirection()
        case .outlineStroke: outlineStroke()
        case .simplifyPath: beginSimplifySession()
        case .traceImage: beginTraceSession()
        case .combine(let operation): combine(operation)
        case .cutWithFront: cutWithFront()
        case .placeTextOnPath: placeTextOnPath()
        case .createTextOutlines: createTextOutlines()
        case .resetTextTransform: resetTextTransform()
        case .blendColors(let order): blendColors(order)
        case .desaturate: adjustColors(name: "Desaturate") { $0.desaturated }
        case .invertColors: adjustColors(name: "Invert Colors") { $0.inverted }
        case .flatten: flattenObjects()
        case .releaseCopies: releaseReplicas()
        case .expandEffects: expandEffects()
        case .copyEffects: copyEffects()
        case .pasteEffects: pasteEffects()
        case .clearEffects: clearEffects()
        }
        resumeEffectSession()
        beginShapeBuilder()
    }

    // MARK: Clipboard

    /// The selection and the images it uses.
    public func copySelection() -> (elements: [Element], images: [ImageID: ImageAsset])? {
        let elements = selectedElements
        guard !elements.isEmpty else { return nil }
        var images: [ImageID: ImageAsset] = [:]
        let tiles = patterns(usedBy: elements)
        for element in elements + tiles.values.flatMap(\.elements) {
            element.forEachDescendant {
                if case .image(let id, _) = $0.content { images[id] = drawing.images[id] }
            }
        }
        return (elements, images)
    }

    /// The tiles these elements need, including tiles used inside tiles.
    public func patterns(usedBy elements: [Element]) -> [PatternID: PatternTile] {
        var result: [PatternID: PatternTile] = [:]
        var pending = elements
        while let element = pending.popLast() {
            element.forEachDescendant {
                for id in $0.style?.patternIDs ?? [] where result[id] == nil {
                    guard let tile = drawing.patterns[id] else { continue }
                    result[id] = tile
                    pending += tile.elements
                }
            }
        }
        return result
    }

    /// Adds foreign elements to the active layer and selects them.
    public func paste(_ elements: [Element], images: [ImageID: ImageAsset] = [:],
                      patterns: [PatternID: PatternTile] = [:], name: String = "Paste") {
        finishPenPath()
        cancelGesture()
        guard !elements.isEmpty, drawing.activeLayer.isEditable else { return }
        edit(name) {
            drawing.images.merge(images) { current, _ in current }
            drawing.patterns.merge(patterns) { current, _ in current }
            // Offset pastes that would land exactly on top of an existing object.
            var offset = Transform.identity
            let geometry = ElementGeometry(images: drawing.images, textEngine: textEngine)
            let existing = Set(drawing.allElements.compactMap { geometry.bounds(of: $0) })
            if let first = elements.first, let bounds = geometry.bounds(of: first) {
                while existing.contains(bounds.offsetBy(Vec2(offset.tx, offset.ty))) {
                    offset.tx += Self.duplicateOffset
                    offset.ty += Self.duplicateOffset
                }
            }
            var added: Set<ElementID> = []
            for element in elements { added.insert(drawing.append(element.transformed(offset))) }
            selection = Selection(elements: added)
        }
    }

    public func placeImage(_ asset: ImageAsset, at center: Vec2? = nil) {
        guard drawing.activeLayer.isEditable, asset.pixelSize.width > 0, asset.pixelSize.height > 0 else { return }
        // Fit comfortably inside the page.
        let fit = min(1, min(drawing.size.width / asset.pixelSize.width, drawing.size.height / asset.pixelSize.height))
        let middle = center ?? drawing.bounds.center
        let origin = middle - Vec2(asset.pixelSize.width, asset.pixelSize.height) * (fit / 2)
        edit("Place Image") {
            let image = drawing.addImage(asset)
            let transform = Transform.scale(fit, fit).concatenating(.translation(origin))
            let id = drawing.append(Element(content: .image(image, transform), opacity: defaults.opacity,
                                            blendMode: defaults.blendMode, shadow: defaults.activeShadow))
            selection = Selection(elements: [id])
        }
    }

    // MARK: Edit

    private func deleteSelection() {
        edit("Delete") {
            drawing.removeAnywhere(selection.elements)
            selection.clear()
        }
    }

    private func duplicate(by transform: Transform, name: String) {
        let sources = selectedTopLevel
        edit(name) {
            var added: Set<ElementID> = []
            for source in sources {
                guard let position = drawing.position(of: source.id) else { continue }
                let copy = drawing.assigningNewIDs(to: source.transformed(transform))
                drawing.layers[position.layer].elements.append(copy)
                added.insert(copy.id)
            }
            selection = Selection(elements: added)
        }
    }

    /// Moves and stretches the selection to fill `frame`. A side of no length, as a straight line
    /// has, cannot be stretched and keeps it.
    public func setSelectionFrame(_ frame: Rect) {
        finishPenPath()
        cancelGesture()
        guard let bounds = selectionBounds, frame != bounds,
              [frame.minX, frame.minY, frame.width, frame.height].allSatisfy(\.isFinite) else { return }
        func stretch(_ old: Double, _ new: Double) -> Double { old > 0 && new > 0 ? new / old : 1 }
        let transform = Transform.translation(-bounds.minX, -bounds.minY)
            .concatenating(.scale(stretch(bounds.width, frame.width), stretch(bounds.height, frame.height)))
            .concatenating(.translation(frame.minX, frame.minY))
        transformSelection(transform, name: "Change Position and Size")
    }

    func transformSelection(_ transform: Transform, name: String) {
        lastTransform = transform
        edit(name) {
            preview = transformPreview(transform, nodesOnly: !selection.nodes.isEmpty)
            applyPreview()
        }
    }

    // MARK: Grouping

    /// Removes the elements and inserts one in the top element's place.
    @discardableResult
    func collapse(_ elements: [Element], into result: Element) -> ElementID? {
        guard let top = elements.last, let position = drawing.position(of: top.id) else { return nil }
        let ids = Set(elements.map(\.id))
        let below = drawing.layers[position.layer].elements[..<position.index].count { ids.contains($0.id) }
        drawing.removeElements(ids)
        let fresh = drawing.assigningNewIDs(to: result)
        drawing.layers[position.layer].elements.insert(fresh, at: position.index - below)
        return fresh.id
    }

    private func group() {
        let members = selectedTopLevel
        edit("Group") {
            if let id = collapse(members, into: Element(content: .group(members))) {
                selection = Selection(elements: [id])
            }
        }
    }

    private func ungroup() {
        let groups = selectedElements.filter(\.isGroup)
        edit("Ungroup") {
            var released: Set<ElementID> = []
            for group in groups {
                // Without the group its effects would go, so they are written out.
                let children = (written(group).children ?? []).map { child -> Element in
                    var child = child
                    child.opacity *= group.opacity
                    return child
                }
                if let position = drawing.position(of: group.id) {
                    drawing.layers[position.layer].elements.replaceSubrange(position.index...position.index, with: children)
                } else {
                    for child in children.reversed() { drawing.insert(child, after: group.id) }
                    drawing.removeAnywhere([group.id])
                }
                released.formUnion(children.map(\.id))
            }
            selection = Selection(elements: selection.elements.subtracting(groups.map(\.id)).union(released))
        }
    }

    private func makeCompoundPath() {
        let members = selectedTopLevel.filter(isShape).map(flat)
        guard let top = members.last, let style = top.style else { return }
        var result = top
        result.content = .compoundPath(members.flatMap(\.contours), style)
        edit("Make Compound Path") {
            if let id = collapse(members, into: result) { selection = Selection(elements: [id]) }
        }
    }

    private func releaseCompoundPath() {
        let compounds = selectedTopLevel.filter { if case .compoundPath = $0.content { true } else { false } }.map(flat)
        edit("Release Compound Path") {
            var released = selection.elements
            for compound in compounds {
                guard let position = drawing.position(of: compound.id), let style = compound.style else { continue }
                let parts = compound.contours.enumerated().map { index, contour -> Element in
                    var part = compound
                    var partStyle = style
                    if index > 0 { partStyle.masked = nil }
                    part.content = .path(contour, partStyle)
                    return drawing.assigningNewIDs(to: part)
                }
                drawing.layers[position.layer].elements.replaceSubrange(position.index...position.index, with: parts)
                released.remove(compound.id)
                released.formUnion(parts.map(\.id))
            }
            selection = Selection(elements: released)
        }
    }

    private func separateParts() {
        let selected = selectedTopLevel
        edit("Separate Parts") {
            var released = selection.elements
            for element in selected {
                let parts = looseParts(of: element)
                guard parts != [element] else { continue }
                if let position = drawing.position(of: element.id) {
                    drawing.layers[position.layer].elements.replaceSubrange(position.index...position.index, with: parts)
                } else {
                    for part in parts.reversed() { drawing.insert(part, after: element.id) }
                    drawing.removeAnywhere([element.id])
                }
                released.remove(element.id)
                released.formUnion(parts.map(\.id))
            }
            selection = Selection(elements: released)
        }
    }

    /// The element as its loose pieces: groups come apart all the way down, and compound paths
    /// where their outlines do not hang together.
    private func looseParts(of element: Element) -> [Element] {
        switch element.content {
        case .group:
            // Without the group its effects would go, so they are written out.
            return (written(element).children ?? []).flatMap { child in
                var child = child
                child.opacity *= element.opacity
                return looseParts(of: child)
            }
        case .compoundPath(let contours, let style) where style.masked == nil:
            func pieces(_ contours: [PathData]) -> [[PathData]] {
                PathData.looseParts(contours, isFilled: style.fill != nil, fillRule: style.fillRule)
            }
            guard pieces(contours).count > 1 else { return [element] }
            let source = written(element)
            return pieces(source.contours).map { contours in
                var part = source
                part.content = contours.count == 1 ? .path(contours[0], style) : .compoundPath(contours, style)
                return drawing.assigningNewIDs(to: part)
            }
        default:
            return [element]
        }
    }

    private func makeMask() {
        let members = selectedTopLevel
        // The contents keep their looks, so the mask's effects stay out of it.
        guard let mask = members.last.map(flat), var style = mask.style else { return }
        style.masked = Array(members.dropLast())
        var result = mask
        result.style = style
        edit("Make Mask") {
            if let id = collapse(members, into: result) { selection = Selection(elements: [id]) }
        }
    }

    private func releaseMask() {
        let masks = selectedTopLevel.filter { $0.style?.masked != nil }
        edit("Release Mask") {
            var released = selection.elements
            for mask in masks {
                guard let position = drawing.position(of: mask.id), var style = mask.style,
                      var contents = style.masked else { continue }
                if mask.effects != nil, let bent = written(mask).style?.masked { contents = bent.suffix(contents.count) }
                style.masked = nil
                var shape = mask
                shape.style = style
                drawing.layers[position.layer].elements.replaceSubrange(position.index...position.index,
                                                                        with: contents + [shape])
                released.formUnion(contents.map(\.id))
            }
            selection = Selection(elements: released)
        }
    }

    // MARK: Arranging

    private static func step(_ elements: [Element], selected: Set<ElementID>, forward: Bool) -> [Element] {
        var result = forward ? Array(elements.reversed()) : elements
        // Each selected element passes one unselected neighbour.
        if result.count > 1 {
            for i in 1..<result.count where selected.contains(result[i].id) && !selected.contains(result[i - 1].id) {
                result.swapAt(i, i - 1)
            }
        }
        return forward ? result.reversed() : result
    }

    private func restack(_ name: String, _ order: ([Element], Set<ElementID>) -> [Element]) {
        let ids = Set(selectedTopLevel.map(\.id))
        edit(name) {
            for i in drawing.layers.indices {
                let elements = drawing.layers[i].elements
                guard elements.contains(where: { ids.contains($0.id) }) else { continue }
                drawing.layers[i].elements = order(elements, ids)
            }
        }
    }

    private func align(_ edge: AlignmentEdge) {
        func offset(_ bounds: Rect, to target: Rect) -> Vec2 {
            switch edge {
            case .left: Vec2(target.minX - bounds.minX, 0)
            case .center: Vec2(target.midX - bounds.midX, 0)
            case .right: Vec2(target.maxX - bounds.maxX, 0)
            case .top: Vec2(0, target.minY - bounds.minY)
            case .middle: Vec2(0, target.midY - bounds.midY)
            case .bottom: Vec2(0, target.maxY - bounds.maxY)
            }
        }

        if selection.nodes.count > 1 {
            let anchors = selection.nodes.compactMap { ref in
                drawing.find(ref.element)?.contours[ref.contour].nodes[ref.node].anchor
            }
            guard let target = Rect.bounding(anchors) else { return }
            edit("Align Anchors") {
                for ref in selection.nodes {
                    drawing.modify(ref.element) { element in
                        var contours = element.contours
                        let node = contours[ref.contour].nodes[ref.node]
                        let delta = offset(Rect(origin: node.anchor, size: .zero), to: target)
                        contours[ref.contour].nodes[ref.node] = node.transformed(.translation(delta))
                        element.setContours(contours)
                    }
                }
            }
            return
        }

        let geometry = self.geometry
        let members = selectedTopLevel
        guard let target = geometry.bounds(of: members) else { return }
        edit("Align") {
            for element in members {
                guard let bounds = geometry.bounds(of: element) else { continue }
                drawing.update(element.transformed(.translation(offset(bounds, to: target))))
            }
        }
    }

    private func distributeAnchors(_ axis: Axis) {
        let value: (Vec2) -> Double = { axis == .horizontal ? $0.x : $0.y }
        let members = pickedNodes.sorted { value($0.node.anchor) < value($1.node.anchor) }
        guard members.count > 2 else { return }
        let first = value(members[0].node.anchor)
        let spacing = (value(members[members.count - 1].node.anchor) - first) / Double(members.count - 1)
        edit("Distribute Points") {
            for (i, member) in members.enumerated() {
                let delta = first + spacing * Double(i) - value(member.node.anchor)
                let offset = axis == .horizontal ? Vec2(delta, 0) : Vec2(0, delta)
                drawing.modify(member.ref.element) { element in
                    var contours = element.contours
                    contours[member.ref.contour].nodes[member.ref.node] = member.node.transformed(.translation(offset))
                    element.setContours(contours)
                }
            }
        }
    }

    private func distribute(_ axis: Axis) {
        if selection.nodes.count > 2 {
            distributeAnchors(axis)
            return
        }
        let geometry = self.geometry
        let value: (Rect) -> Double = { axis == .horizontal ? $0.midX : $0.midY }
        let members = selectedTopLevel.compactMap { element in geometry.bounds(of: element).map { (element, $0) } }
            .sorted { value($0.1) < value($1.1) }
        guard members.count > 2 else { return }
        let first = value(members[0].1)
        let spacing = (value(members[members.count - 1].1) - first) / Double(members.count - 1)
        edit("Distribute") {
            for (i, member) in members.enumerated() {
                let delta = first + spacing * Double(i) - value(member.1)
                let offset = axis == .horizontal ? Vec2(delta, 0) : Vec2(0, delta)
                drawing.update(member.0.transformed(.translation(offset)))
            }
        }
    }

    /// Every anchor of the selected paths.
    private var allAnchors: Set<NodeRef> {
        nodes(of: Set(selectedElements.flatMap(leaves).map(\.id))) { _ in true }
    }

    private func flip(_ axis: Axis) {
        let anchors = pickedNodes.map { Rect($0.node.anchor, $0.node.anchor) }
        let bounds = anchors.dropFirst().reduce(anchors.first) { $0?.union($1) }
        guard let center = (bounds ?? selectionBounds)?.center else { return }
        let transform = axis == .horizontal
            ? Transform.scale(-1, 1, around: center) : Transform.scale(1, -1, around: center)
        transformSelection(transform, name: axis == .horizontal ? "Flip Horizontal" : "Flip Vertical")
    }

    // MARK: Paths

    private func addAnchors() {
        edit("Add Anchors") {
            for element in selectedElements where !element.contours.isEmpty {
                drawing.modify(element.id) { $0.setContours($0.contours.map { $0.addingMidpointNodes() }) }
            }
            selection.nodes = []
        }
    }

    private func deleteAnchors() {
        var byElement: [ElementID: [Int: Set<Int>]] = [:]
        for ref in selection.nodes { byElement[ref.element, default: [:]][ref.contour, default: []].insert(ref.node) }
        edit("Delete Anchors") {
            var removed: Set<ElementID> = []
            for (id, contourNodes) in byElement {
                drawing.modify(id) { element in
                    var contours: [PathData] = []
                    for (c, contour) in element.contours.enumerated() {
                        guard let doomed = contourNodes[c] else {
                            contours.append(contour)
                            continue
                        }
                        // A contour needs two anchors to be worth keeping.
                        if contour.nodes.count - doomed.count >= 2 { contours.append(contour.removingNodes(doomed)) }
                    }
                    if contours.isEmpty { removed.insert(id) } else { element.setContours(contours) }
                }
            }
            drawing.removeAnywhere(removed)
            selection.elements.subtract(removed)
            selection.nodes = []
        }
    }

    private var selectedNodes: [(ref: NodeRef, node: BezierNode)] {
        selection.nodes.compactMap { ref in
            guard let contours = drawing.find(ref.element)?.contours, contours.indices.contains(ref.contour),
                  contours[ref.contour].nodes.indices.contains(ref.node) else { return nil }
            return (ref, contours[ref.contour].nodes[ref.node])
        }
    }

    private func convertAnchors(smooth: Bool) {
        edit(smooth ? "Make Curve" : "Make Corner") {
            for (ref, node) in selectedNodes {
                drawing.modify(ref.element) { element in
                    var contours = element.contours
                    if !smooth {
                        contours[ref.contour].nodes[ref.node] = node.removingHandles()
                    } else if node.isCorner {
                        contours[ref.contour].nodes[ref.node] = node.removingHandles()
                        contours[ref.contour] = contours[ref.contour].convertingNode(ref.node, handle: nil)
                    }
                    element.setContours(contours)
                }
            }
        }
    }

    private func joinPaths() {
        let open = selectedElements.filter { isOpenPath($0) }
        guard let top = open.last, var joined = top.path else { return }
        if open.count == 1 {
            edit("Close Path") {
                drawing.modify(top.id) { $0.takePath(joined.closing(), from: [top]) }
                selection.nodes = []
            }
            return
        }
        var sources = [top]
        for element in open.dropLast() {
            guard let path = element.path else { continue }
            let result = joined.joining(path)
            joined = result.path
            var moved = element
            moved.path = result.moved
            sources.append(moved)
        }
        edit("Join Paths") {
            drawing.removeAnywhere(Set(open.dropLast().map(\.id)))
            drawing.modify(top.id) { $0.takePath(joined, from: sources) }
            selection = Selection(elements: [top.id])
        }
    }

    private func reverseDirection() {
        edit("Reverse Path Direction") {
            for element in selectedElements where !element.contours.isEmpty {
                drawing.modify(element.id) { $0.reverseContours() }
            }
            selection.nodes = []
        }
    }

    private func outlineStroke() {
        let members = selectedElements.filter { isShape($0) && $0.style?.visibleStroke != nil }.map(flat)
        edit("Stroke to Shape") {
            var results: Set<ElementID> = []
            for element in members {
                guard let style = element.style, let stroke = style.visibleStroke else { continue }
                if let tiles = geometry.brushed(element) {
                    let group = drawing.assigningNewIDs(to: ElementGeometry.replacingStroke(of: element, with: tiles.elements))
                    drawing.modify(element.id) {
                        $0 = group
                        $0.id = element.id
                    }
                    results.insert(element.id)
                    continue
                }
                let outline = booleanEngine.strokeArea(element.contours, stroke)
                guard !outline.isEmpty else { continue }
                var result = element
                let outlineStyle = Style(fill: .color(stroke.color), fillRule: .evenOdd)
                result.content = outline.count == 1
                    ? .path(outline[0], outlineStyle) : .compoundPath(outline, outlineStyle)
                if style.fill != nil || style.masked != nil {
                    // Keep the filled shape underneath, without its stroke.
                    result = drawing.assigningNewIDs(to: result)
                    drawing.insert(result, after: element.id)
                    drawing.modify(element.id) {
                        $0 = element
                        $0.style?.stroke = nil
                    }
                } else {
                    drawing.modify(element.id) { $0 = result }
                }
                results.insert(result.id)
            }
            selection = Selection(elements: results)
        }
    }

    /// What a cut slices, and what it slices with.
    ///
    /// Lines cut the shapes selected with them however the two are stacked;
    /// where the selection is all shapes, the front one cuts the rest.
    private func cutParts() -> (targets: [Element], blades: [Element])? {
        let members = selectedTopLevel.filter(isShape).map(flat)
        guard members.count > 1 else { return nil }
        var blades = members.filter { isOpenPath($0) }
        if blades.count == members.count { blades = members.filter { !coversArea($0) } }
        if blades.isEmpty { blades = [members[members.count - 1]] }
        let bladeIDs = Set(blades.map(\.id))
        let targets = members.filter { !bladeIDs.contains($0.id) && coversArea($0) && $0.style?.masked == nil }
        return targets.isEmpty ? nil : (targets, blades)
    }

    /// Whether there is something to slice: a closed shape, or one left open
    /// that still reads as a shape because it is filled or its ends meet.
    private func coversArea(_ element: Element) -> Bool {
        guard case .path(let path, let style) = element.content else { return isShape(element) }
        if path.closed { return true }
        guard let first = path.nodes.first?.anchor, let last = path.nodes.last?.anchor,
              let bounds = path.bounds else { return false }
        // A straight line encloses nothing, however it is painted.
        let chord = last - first
        let points = path.nodes.flatMap { [$0.inPoint, $0.anchor, $0.outPoint] }
        if points.allSatisfy({ abs(chord.cross($0 - first)) <= 1e-6 * max(chord.length, 1) }) { return false }
        return style.fill != nil || chord.length <= 0.02 * max(bounds.width, bounds.height)
    }

    private func cutWithFront() {
        guard let (targets, blades) = cutParts() else { return }
        let cuts = targets
            .map { (target: $0, pieces: pieces(of: $0, cutBy: blades)) }
            .filter { $0.pieces.count > 1 }
        // A blade that misses everything is left where it is.
        guard !cuts.isEmpty else { return }
        edit("Cut") {
            var results: Set<ElementID> = []
            for (target, pieces) in cuts {
                guard var style = target.style else { continue }
                style.fillRule = .evenOdd
                var previous = target.id
                for contours in pieces {
                    var piece = target
                    piece.content = contours.count == 1
                        ? .path(contours[0], style) : .compoundPath(contours, style)
                    piece = drawing.assigningNewIDs(to: piece)
                    drawing.insert(piece, after: previous)
                    previous = piece.id
                    results.insert(piece.id)
                }
            }
            drawing.removeAnywhere(Set(cuts.map(\.target.id) + blades.map(\.id)))
            selection = Selection(elements: results)
        }
    }

    /// The separate parts `target` falls into along the outlines of `blades`:
    /// either lines, or a single shape.
    private func pieces(of target: Element, cutBy blades: [Element]) -> [[PathData]] {
        guard let blade = blades.first,
              let rule = target.style?.fillRule, let bladeRule = blade.style?.fillRule else { return [] }
        let shape = (contours: target.contours, rule: rule)
        let parts: [[PathData]]
        if isOpenPath(blade) {
            // A line has no area, so cut out a hairline along it.
            let knife = booleanEngine.outlineStroke(blades.flatMap(\.contours),
                                                    LineStyle(width: 0.01, cap: .butt, join: .round))
            parts = [booleanEngine.combine([shape, (knife, .nonZero)], .subtract)]
        } else {
            let area = (contours: blade.contours, rule: bladeRule)
            parts = [booleanEngine.combine([shape, area], .intersection),
                     booleanEngine.combine([shape, area], .subtract)]
        }
        return parts.flatMap { booleanEngine.pieces($0) }
    }

    /// A mirror or repeat counts as the single shape all its copies make up.
    private func flattened(_ element: Element) -> Element {
        guard isShapeReplica(element) else { return element }
        let parts = leaves(drawing.expanded(element))
        guard var style = parts.last?.style else { return element }
        style.fillRule = .nonZero
        var result = element
        let united = booleanEngine.combine(parts.map { (contours: $0.contours, rule: $0.style!.fillRule) }, .union)
        result.content = united.count == 1 ? .path(united[0], style) : .compoundPath(united, style)
        return result
    }

    private func combine(_ operation: BooleanOperation) {
        let members = selectedTopLevel.filter { isShape($0) || isShapeReplica($0) }.map { flattened(flat($0)) }
        guard members.count > 1, let bottom = members.first, let top = members.last else { return }
        let shapes = members.map { (contours: $0.contours, rule: $0.style!.fillRule) }
        let contours = booleanEngine.combine(shapes, operation)

        // The result looks like one of its sources: what is cut from keeps its
        // look, otherwise the front shape gives it.
        var result = operation == .subtract ? bottom : top
        var style = result.style!
        style.masked = nil
        style.stroke = style.stroke?.withoutArrows
        // A gradient was laid out on the old outline; fit it to the new one.
        if operation != .subtract, let gradient = style.fill?.gradient,
           let bounds = Rect.union(contours.map(\.bounds)) {
            style.fillTransform = .default(for: bounds, centered: gradient.kind == .radial)
        }
        style.fillRule = .evenOdd
        if contours.count == 1 {
            result.content = .path(contours[0], style)
        } else {
            result.content = .compoundPath(contours, style)
        }

        let name: String = switch operation {
        case .union: "Unite"
        case .intersection: "Intersect"
        case .subtract: "Subtract Front"
        case .exclude: "Exclude"
        }
        edit(name) {
            if contours.isEmpty {
                drawing.removeElements(Set(members.map(\.id)))
                selection.clear()
                return
            }
            if operation == .subtract, let position = drawing.position(of: bottom.id) {
                let fresh = drawing.assigningNewIDs(to: result)
                drawing.layers[position.layer].elements[position.index] = fresh
                drawing.removeElements(Set(members.dropFirst().map(\.id)))
                selection = Selection(elements: [fresh.id])
            } else if let id = collapse(members, into: result) {
                selection = Selection(elements: [id])
            }
        }
    }

    // MARK: Text

    private func placeTextOnPath() {
        guard let (text, path) = textAndPath(), case .text(let box, let textStyle) = text.content,
              let contour = path.path else { return }
        var result = path
        // A path is one line.
        let line = box.text.split(whereSeparator: \.isNewline).joined(separator: " ")
        let run = TextRun(text: line, fontName: box.fontName, fontSize: box.fontSize)
        var style = textStyle
        // The gradient belonged to the text box; fit it to the new shape.
        if let gradient = style.fill?.gradient, let bounds = contour.bounds {
            style.fillTransform = .default(for: bounds, centered: gradient.kind == .radial)
        }
        result.content = .textOnPath(contour, run, style)
        edit("Place Text on Path") {
            drawing.removeElements([text.id])
            drawing.update(result)
            selection = Selection(elements: [result.id])
        }
    }

    private func createTextOutlines() {
        let texts = selectedElements.filter(\.hasEditableText)
        edit("Create Outlines") {
            for element in texts {
                let contours: [PathData]
                switch element.content {
                case .text(let box, _): contours = textEngine.layout(box).contours
                case .textOnPath(let path, let run, _): contours = textEngine.layout(run, along: path).contours
                default: continue
                }
                guard !contours.isEmpty, var style = element.style else { continue }
                style.fillRule = .nonZero
                drawing.modify(element.id) { $0.content = .compoundPath(contours, style) }
            }
        }
    }

    private func resetTextTransform() {
        let geometry = self.geometry
        edit("Reset Text Transform") {
            for element in selectedElements where element.hasEditableText {
                let center = geometry.bounds(of: element)?.center
                drawing.modify(element.id) { target in
                    switch target.content {
                    case .text(var box, let style):
                        box.transform = .identity
                        let size = textEngine.layout(box).naturalSize
                        box.transform = .translation((center ?? .zero) - Vec2(size.width, size.height) / 2)
                        target.content = .text(box, style)
                    case .textOnPath(let path, var run, let style):
                        run.transform = .identity
                        target.content = .textOnPath(path, run, style)
                    default:
                        break
                    }
                }
            }
        }
    }

    public func setText(_ text: String, of id: ElementID) {
        guard let element = drawing.find(id), element.hasEditableText else { return }
        edit("Edit Text") {
            if text.isEmpty, case .text = element.content {
                drawing.removeAnywhere([id])
                selection.elements.remove(id)
            } else {
                drawing.modify(id) { $0.text = text }
            }
        }
    }

    // MARK: Colour

    private func blendColors(_ order: ColorBlendOrder) {
        var members = selectedElements.filter { $0.style?.fill?.color != nil }
        let geometry = self.geometry
        if order != .backToFront {
            members.sort { a, b in
                let ca = geometry.bounds(of: a)?.center ?? .zero
                let cb = geometry.bounds(of: b)?.center ?? .zero
                return order == .horizontal ? ca.x < cb.x : ca.y < cb.y
            }
        }
        guard members.count > 2, let from = members.first?.style?.fill?.color,
              let to = members.last?.style?.fill?.color else { return }
        edit("Blend Colors") {
            for (i, element) in members.enumerated() {
                let color = from.blended(with: to, fraction: Double(i) / Double(members.count - 1))
                drawing.modify(element.id) { $0.style?.fill = .color(color) }
            }
        }
    }

    /// Changes every colour in the selection.
    public func adjustColors(name: String, scope: Element.ColorScope = .all, _ transform: (InkColor) -> InkColor) {
        edit(name) {
            preview = adjustmentPreview(scope: scope, transform)
            applyPreview()
        }
    }

    private func adjustmentPreview(scope: Element.ColorScope, _ transform: (InkColor) -> InkColor) -> Preview {
        var result = Preview()
        for var top in selectedRoots {
            for id in top.allIDs.intersection(selection.elements) {
                top.modify(id) { $0 = $0.adjustingColors(scope: scope, transform) }
            }
            result.replacements[top.id] = top
        }
        return result
    }

    /// Shows an adjustment without committing it, for live sliders.
    public func previewColorAdjustment(scope: Element.ColorScope = .all, _ transform: (InkColor) -> InkColor) {
        preview = adjustmentPreview(scope: scope, transform)
        var change = ChangeSet()
        change.dirty = previewBounds()
        change.selectionChanged = true
        notify(change)
    }

    public func commitColorAdjustment(name: String = "Adjust Colors") {
        guard !preview.isEmpty else { return }
        edit(name) { applyPreview() }
    }

    public func cancelColorAdjustment() {
        var change = ChangeSet()
        change.dirty = previewBounds()
        change.selectionChanged = true
        preview = Preview()
        notify(change)
    }
}
