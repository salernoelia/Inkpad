import InkGeometry
import InkModel

/// Working inside a group: its parts are picked, arranged and drawn next to as if they were on
/// the layer itself, and everything around the group is out of reach.
extension Editor {
    // MARK: Going in and out

    /// The groups around what is being worked on, from the outside in.
    public var focusPath: [Element] {
        guard let focus, let top = drawing.locate(focus).map({ drawing[$0.position] }) else { return [] }
        var path = [top]
        while let last = path.last, last.id != focus, let next = last.children?.first(where: { $0.find(focus) != nil }) {
            path.append(next)
        }
        return path
    }

    public var canFocus: Bool { selection.nodes.isEmpty && singleSelection.map(hasParts) == true }

    func hasParts(_ element: Element) -> Bool { element.children?.isEmpty == false }

    /// Works on the parts of the one selected group.
    public func focusOnSelection() {
        guard canFocus, let group = singleSelection else { return }
        enter(group.id)
    }

    /// Goes into a group. Groups that hold nothing but another group are passed through.
    func enter(_ id: ElementID) {
        // Its parts are where they look to be only without the effects.
        if let owner = effectOwner(of: id), owner != sourceEdit {
            editSource(owner)
            tool = .select
        }
        var target = id
        while let children = drawing.find(target)?.children, children.count == 1, hasParts(children[0]),
              children[0].effects?.isActive != true {
            target = children[0].id
        }
        move(to: target, selecting: [])
    }

    /// Goes back to what is around the focused group, which stays selected.
    public func leaveFocus(completely: Bool = false) {
        let path = focusPath
        guard let first = path.first else { return }
        // Past the groups that were gone through on the way in.
        var level = path.count - 1
        while level > 0, path[level - 1].children?.count == 1 { level -= 1 }
        if completely || level == 0 {
            move(to: nil, selecting: [first.id])
        } else {
            move(to: path[level - 1].id, selecting: [path[level].id])
        }
    }

    /// Goes out until there is something at `point`, or all the way.
    func leaveFocus(towards point: Vec2) {
        while focus != nil, pickElement(at: point) == nil { leaveFocus() }
        guard !selection.isEmpty else { return }
        selection.clear()
        notifySelection()
    }

    private func move(to group: ElementID?, selecting ids: Set<ElementID>) {
        finishPenPath()
        endTextEditing()
        cancelGesture()
        finishSimplifySession()
        finishTraceSession()
        finishShapeBuilder()
        finishEffectSession()
        // These tools set something up for what is selected.
        if tool == .warp || tool == .shapeBuilder || tool.replicates { tool = .select }
        let before = snapshot
        focus = group
        // New objects go where the group is.
        if let group, let position = drawing.locate(group)?.position { drawing.activeLayerID = drawing.layers[position.layer].id }
        selection = Selection(elements: ids)
        sanitizeSelection()
        transformPivot = nil
        liveShape = nil
        var change = changes(from: before)
        change.redrawAll = true
        change.selectionChanged = true
        change.toolStateChanged = true
        notify(change)
    }

    /// Goes out as far as needed when the group is gone, out of reach, or not where the
    /// selection is. Says what has to be drawn anew.
    func sanitizeFocus() -> ChangeSet {
        var change = ChangeSet()
        guard focus != nil else { return change }
        let known = focusPath.last { group in
            guard hasParts(group), let position = drawing.locate(group.id)?.position else { return false }
            let layer = drawing.layers[position.layer]
            return layer.isEditable && layer.id == drawing.activeLayerID
                && !selection.contains(group.id) && selection.elements.isSubset(of: group.allIDs)
        }
        guard known?.id != focus else { return change }
        focus = known?.id
        change.redrawAll = true
        change.toolStateChanged = true
        return change
    }

    // MARK: Reach

    /// The layers as far as they can be worked on: in a focused group, only its parts.
    var reachableLayers: [InkLayer] {
        guard let focus, !isUnfolded else { return drawing.workingLayers }
        guard let (group, position) = drawing.locate(focus) else { return [] }
        var layer = drawing.layers[position.layer]
        layer.elements = group.children ?? []
        return [layer]
    }

    /// What there is to align with: all that shows, with the focused group taken apart.
    var surroundings: [Element] {
        let elements = drawing.workingLayers.filter(\.visible).flatMap(\.elements)
        guard let focus, !isUnfolded, let root = drawing.topLevelID(of: focus) else { return elements }
        return elements.filter { $0.id != root } + reachableLayers.flatMap(\.elements)
    }

    /// Runs `body` with the focused group's parts in place of the objects of its layer, so that
    /// adding, removing and stacking them needs nothing special, and puts them back afterwards.
    @discardableResult
    func insideFocus<T>(_ body: () -> T) -> T {
        guard let focus, !isUnfolded, let (group, position) = drawing.locate(focus), let parts = group.children else { return body() }
        let layer = drawing.layers[position.layer]
        drawing.layers[position.layer].elements = parts
        isUnfolded = true
        let result = body()
        isUnfolded = false
        guard let index = drawing.layerIndex(layer.id) else { return result }
        let changed = drawing.layers[index].elements
        drawing.layers[index].elements = layer.elements
        if changed.isEmpty { drawing.removeAnywhere([focus]) } else { drawing.modify(focus) { $0.setChildren(changed) } }
        return result
    }

    /// Previews are of top-level objects, so parts are shown in the one they belong to.
    func grounded(_ preview: Preview) -> Preview {
        guard focus != nil, !isUnfolded else { return preview }
        var result = preview
        result.replacements = [:]
        for (id, element) in preview.replacements {
            guard let top = drawing.topLevelID(of: id), top != id,
                  var whole = result.replacements[top] ?? drawing.element(top) else {
                result.replacements[id] = element
                continue
            }
            whole.modify(id) { $0 = element }
            result.replacements[top] = whole
        }
        return result
    }
}
