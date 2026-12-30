import InkGeometry
import InkModel

/// Several fields run one after the other, in the document.
private struct ChainedField: PointField {
    var fields: [any PointField]
    var step: Double { fields.map(\.step).min() ?? 1e-3 }
    func map(_ p: Vec2) -> Vec2 { fields.reduce(p) { $1.map($0) } }
}

/// Where the anchors of a path show, given the effects on it and on the groups
/// around it.
enum NodePlacement {
    case plain
    case mapped(any PointField)
    /// Its outline has been replaced, so its anchors have no place on it.
    case hidden

    var isPlain: Bool { if case .plain = self { true } else { false } }

    func place(_ node: BezierNode) -> BezierNode? {
        switch self {
        case .plain: return node
        case .hidden: return nil
        case .mapped(let field):
            let linear = field.jacobian(at: node.anchor)
            let anchor = field.map(node.anchor)
            return BezierNode(inPoint: anchor + linear.applyVector(node.inPoint - node.anchor), anchor: anchor,
                              outPoint: anchor + linear.applyVector(node.outPoint - node.anchor))
        }
    }

    /// The node that shows where `t` takes the picture of `node`.
    func moving(_ node: BezierNode, by t: Transform) -> BezierNode {
        guard case .mapped(let field) = self, let shown = place(node),
              let inverse = field.jacobian(at: node.anchor).inverted() else { return node.transformed(t) }
        let target = shown.transformed(t)
        let anchor = node.anchor + inverse.applyVector(target.anchor - shown.anchor)
        return BezierNode(inPoint: anchor + inverse.applyVector(target.inPoint - target.anchor), anchor: anchor,
                          outPoint: anchor + inverse.applyVector(target.outPoint - target.anchor))
    }

    /// The place in the path's own space that shows at `point`, near `node`.
    func source(of point: Vec2, near node: BezierNode) -> Vec2 {
        guard case .mapped(let field) = self,
              let inverse = field.jacobian(at: node.anchor).inverted() else { return point }
        return node.anchor + inverse.applyVector(point - field.map(node.anchor))
    }
}

extension Editor {
    // MARK: Anchors under effects

    /// The top-level element around `id`, as it is shown during a drag.
    private func shownTop(of id: ElementID) -> Element? {
        for top in preview.replacements.values where top.find(id) != nil { return top }
        return drawing.locate(id).map { drawing[$0.position] }
    }

    private func bends(_ element: Element) -> Bool { element.id != sourceEdit && element.effects?.isActive == true }

    /// The paths of `id` with the places of their anchors.
    func placedLeaves(of id: ElementID, in top: Element? = nil) -> [(leaf: Element, placement: NodePlacement)] {
        guard let top = top ?? shownTop(of: id) else { return [] }
        var result: [(leaf: Element, placement: NodePlacement)] = []
        let geometry = self.geometry
        /// `fields` run from the inside out.
        func visit(_ element: Element, _ fields: [any PointField]?, inside: Bool) {
            var fields = fields
            if fields != nil, bends(element) {
                if let own = geometry.effectField(of: element) { fields?.insert(own, at: 0) } else { fields = nil }
            }
            let inside = inside || element.id == id
            if let children = element.children {
                for child in children where inside || child.find(id) != nil { visit(child, fields, inside: inside) }
            } else if inside {
                let placement: NodePlacement = fields.map { $0.isEmpty ? .plain : .mapped(ChainedField(fields: $0)) } ?? .hidden
                result.append((element, placement))
            }
        }
        visit(top, [], inside: false)
        return result
    }

    func placement(of id: ElementID, in top: Element? = nil) -> NodePlacement {
        placedLeaves(of: id, in: top).first?.placement ?? .plain
    }

    /// The element as it is painted, with the effects of the groups around it.
    func painted(_ element: Element) -> Element {
        guard let top = shownTop(of: element.id) else { return element }
        var outer: Element?
        func visit(_ candidate: Element) {
            if bends(candidate) {
                outer = candidate
            } else if candidate.id != element.id, let next = candidate.children?.first(where: { $0.find(element.id) != nil }) {
                visit(next)
            }
        }
        visit(top)
        guard let outer else { return element }
        return geometry.resolved(outer).find(element.id) ?? element
    }

    /// Whether the element shows as something else than its own outlines.
    func isBent(_ element: Element) -> Bool { bends(element) }

    /// Plain outlines of a shape with effects, for commands that work on areas.
    func flat(_ element: Element) -> Element {
        guard element.effects != nil else { return element }
        var element = element
        // Those commands deal with strokes themselves.
        element.effects?.distortStroke = false
        return fineGeometry.resolved(element)
    }

    /// The element with its effects written out for good, ready to be stored.
    func written(_ element: Element) -> Element {
        guard element.effects != nil else { return element }
        return drawing.assigningNewIDs(to: fineGeometry.resolved(element))
    }

    /// For outlines that are kept, which may be enlarged later.
    var fineGeometry: ElementGeometry {
        var result = geometry
        result.tolerance = ElementGeometry.fineTolerance
        result.source = nil
        return result
    }

    // MARK: Editing the source

    /// Shows an object's own outlines for editing, with the finished look as a
    /// faint picture behind them.
    public func editSource(_ id: ElementID) {
        guard let element = drawing.find(id), element.effects?.isActive == true, sourceEdit != id else { return }
        finishPenPath()
        cancelGesture()
        sourceEdit = id
        selection = Selection(elements: [id])
        if leaves(element).contains(where: { !$0.contours.isEmpty }) { tool = .directSelect }
        publishSourceChange(element)
    }

    public func finishSourceEdit() {
        guard let id = sourceEdit else { return }
        cancelGesture()
        let element = drawing.find(id)
        let stale = element.flatMap { geometry.styleBounds(of: $0) }
        sourceEdit = nil
        // With the effects back its parts are no longer where they look to be.
        if focusPath.contains(where: { $0.id == id }) { leaveFocus(completely: true) }
        publishSourceChange(element, stale: stale)
    }

    private func publishSourceChange(_ element: Element?, stale: Rect? = nil) {
        // The same element now covers a different area.
        boundsCache.removeAll()
        var change = ChangeSet()
        change.documentChanged = true
        change.selectionChanged = true
        change.toolStateChanged = true
        change.dirty = Rect.union(stale, element.flatMap { geometry.styleBounds(of: $0) })
        change.redrawAll = change.dirty == nil
        notify(change)
    }

    /// The innermost object around `leaf` that has effects.
    func effectOwner(of leaf: ElementID) -> ElementID? {
        guard let top = drawing.locate(leaf).map({ drawing[$0.position] }) else { return nil }
        var owner: ElementID?
        var next: Element? = top
        while let element = next {
            if element.effects?.isActive == true { owner = element.id }
            next = element.id == leaf ? nil : element.children?.first { $0.find(leaf) != nil }
        }
        return owner
    }

    // MARK: Stack

    /// The effects an inspector shows: those being set up, or those of the one
    /// selected object.
    public var effectStack: EffectStack? { effectSession?.stack ?? singleSelection?.effects }

    private func editStack(_ name: String, _ body: (inout EffectStack) -> Void) {
        finishEffectSession()
        guard let element = singleSelection, var stack = element.effects else { return }
        body(&stack)
        guard stack != element.effects else { return }
        edit(name) { drawing.modify(element.id) { $0.effects = stack.effects.isEmpty ? nil : stack } }
        resumeEffectSession()
    }

    /// With the tool still picked, its cage comes back after a command.
    func resumeEffectSession() {
        if tool == .warp, effectSession == nil { beginEffectSession() }
    }

    public func setEffect(_ id: EffectID, enabled: Bool) {
        editStack(enabled ? "Show Effect" : "Hide Effect") { stack in
            for i in stack.effects.indices where stack.effects[i].id == id { stack.effects[i].enabled = enabled }
        }
    }

    public func moveEffect(from source: Int, to destination: Int) {
        editStack("Reorder Effects") { stack in
            guard stack.effects.indices.contains(source) else { return }
            let effect = stack.effects.remove(at: source)
            stack.effects.insert(effect, at: min(max(0, destination), stack.effects.count))
        }
    }

    public func removeEffect(_ id: EffectID) {
        editStack("Remove Effect") { $0.effects.removeAll { $0.id == id } }
    }

    /// Goes back to setting up one of the selected object's effects.
    public func adjustEffect(_ id: EffectID) {
        finishEffectSession()
        guard singleSelection?.effects?.effects.contains(where: { $0.id == id }) == true else { return }
        switchToWarp { self.beginEffectSession(id) }
    }

    public func addEffect(_ template: Effect.Kind.Template) {
        finishEffectSession()
        guard !selection.isEmpty else { return }
        switchToWarp { self.beginEffectSession(adding: template) }
    }

    private func switchToWarp(_ begin: () -> Void) {
        tool = .warp
        // Picking the tool starts on the last effect; this is about another.
        cancelEffectSession()
        begin()
        publishToolState()
    }

    public var canAddEffect: Bool {
        !selection.isEmpty && (effectStack?.effects.count ?? 0) < EffectStack.maximumEffects
    }

    // MARK: Commands

    /// Turns the effects into the object's own outlines, those being set up included, so that
    /// there is nothing left to adjust.
    public func applyEffects() {
        finishEffectSession()
        // The tool would start on another effect or mirror right away.
        if tool == .warp || tool.replicates { tool = .select }
        perform(.expandEffects)
    }

    func copyEffects() {
        copiedEffects = selectedElements.lazy.compactMap(\.effects).first
        publishToolState()
    }

    func pasteEffects() {
        guard let copied = copiedEffects else { return }
        edit("Paste Effects") {
            for element in selectedElements {
                var stack = copied
                stack.frame = Self.effectFrame(for: element)
                stack.effects = stack.effects.map { Effect($0.kind, enabled: $0.enabled) }
                drawing.modify(element.id) { $0.effects = stack }
            }
        }
    }

    func clearEffects() {
        edit("Clear Effects") {
            for element in selectedElements { drawing.modify(element.id) { $0.effects = nil } }
        }
    }

    /// Writes what the effects make of an object into the drawing. A linked mirror or repeat
    /// counts as one of them: an effect that holds its objects.
    func expandEffects() {
        let replicas = selectedReplicas
        let targets = selectedElements.filter { $0.effects != nil && $0.replicator == nil }
        edit("Apply Effects") {
            var selected = selection.elements
            for element in targets {
                selected.remove(element.id)
                selected.insert(replace(element.id, with: fineGeometry.writtenOut(element)))
            }
            for replica in replicas {
                guard let current = drawing.find(replica.id) else { continue }
                var plain = drawing.expanded(current)
                if plain.effects != nil { plain = fineGeometry.writtenOut(plain) }
                selected.subtract(current.allIDs)
                selected.insert(replace(current.id, with: plain))
            }
            selection = Selection(elements: selected)
        }
        endGuide(of: replicas)
    }
}
