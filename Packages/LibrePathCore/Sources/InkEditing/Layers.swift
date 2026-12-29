import Foundation
import InkGeometry
import InkModel

/// Layer and document level changes.
extension Editor {
    public func addLayer() {
        guard tileEdit == nil else { return }
        finishPenPath()
        edit("Add Layer", everywhere: true) {
            let id = drawing.makeLayerID()
            let layer = InkLayer(id: id, name: drawing.uniqueLayerName(),
                                 highlightColor: Drawing.highlightColor(at: drawing.layers.count))
            drawing.layers.insert(layer, at: drawing.activeLayerIndex + 1)
            drawing.activeLayerID = id
        }
    }

    public var canDeleteLayer: Bool { tileEdit == nil && drawing.layers.count > 1 }

    public func deleteLayer(_ id: LayerID) {
        guard canDeleteLayer, let index = drawing.layerIndex(id) else { return }
        finishPenPath()
        edit("Delete Layer", everywhere: true) {
            drawing.layers.remove(at: index)
            if drawing.activeLayerID == id {
                drawing.activeLayerID = drawing.layers[min(index, drawing.layers.count - 1)].id
            }
        }
    }

    public func duplicateLayer(_ id: LayerID) {
        guard tileEdit == nil, let index = drawing.layerIndex(id) else { return }
        finishPenPath()
        edit("Duplicate Layer", everywhere: true) {
            var copy = drawing.layers[index]
            copy.id = drawing.makeLayerID()
            copy.name = copy.name + " copy"
            copy.highlightColor = Drawing.highlightColor(at: drawing.layers.count)
            copy.elements = copy.elements.map { drawing.assigningNewIDs(to: $0) }
            drawing.layers.insert(copy, at: index + 1)
            drawing.activeLayerID = copy.id
        }
    }

    /// Moves a layer; index 0 is the back.
    public func moveLayer(from source: Int, to destination: Int) {
        guard tileEdit == nil, drawing.layers.indices.contains(source), drawing.layers.indices.contains(destination),
              source != destination else { return }
        edit("Reorder Layers", everywhere: true) {
            let layer = drawing.layers.remove(at: source)
            drawing.layers.insert(layer, at: destination)
        }
    }

    private func modifyLayer(_ id: LayerID, _ name: String, _ body: (inout InkLayer) -> Void) {
        guard let index = drawing.layerIndex(id) else { return }
        edit(name, everywhere: true) { body(&drawing.layers[index]) }
    }

    public func renameLayer(_ id: LayerID, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        modifyLayer(id, "Rename Layer") { $0.name = trimmed }
    }

    public func setLayer(_ id: LayerID, visible: Bool) {
        finishPenPath()
        modifyLayer(id, visible ? "Show Layer" : "Hide Layer") { $0.visible = visible }
    }

    public func setLayer(_ id: LayerID, locked: Bool) {
        finishPenPath()
        modifyLayer(id, locked ? "Lock Layer" : "Unlock Layer") { $0.locked = locked }
    }

    public func setLayer(_ id: LayerID, opacity: Double) {
        modifyLayer(id, "Layer Opacity") { $0.opacity = min(1, max(0, opacity)) }
    }

    public func setLayer(_ id: LayerID, blendMode: InkBlendMode) {
        modifyLayer(id, "Layer Blend Mode") { $0.blendMode = blendMode }
    }

    public func activateLayer(_ id: LayerID) {
        guard tileEdit == nil, drawing.layerIndex(id) != nil, drawing.activeLayerID != id else { return }
        finishPenPath()
        let before = snapshot
        drawing.activeLayerID = id
        // Choosing a layer is navigation, not an edit worth undoing.
        let left = sanitizeFocus()
        sanitizeSelection()
        var change = changes(from: before)
        change.formUnion(left)
        notify(change)
    }

    /// Moves the selected objects onto another layer, keeping their order.
    public func moveSelection(toLayer id: LayerID) {
        let members = selectedTopLevel
        guard tileEdit == nil, !members.isEmpty, let target = drawing.layerIndex(id), drawing.layers[target].isEditable else { return }
        edit("Move to Layer") {
            drawing.removeElements(Set(members.map(\.id)))
            drawing.layers[target].elements += members
            drawing.activeLayerID = id
        }
    }

    // MARK: Document

    /// With `scalingArtwork` everything on the page grows or shrinks along, lines, guides and
    /// grid included. On a page of other proportions it is made to fit, in the middle.
    public func setSize(_ size: Size2, scalingArtwork: Bool = false) {
        guard size.width.isFinite, size.height.isFinite else { return }
        let clamp = { min(Drawing.maximumDimension, max(Drawing.minimumDimension, $0)) }
        let old = drawing.size, new = Size2(clamp(size.width), clamp(size.height))
        let factor = min(new.width / old.width, new.height / old.height)
        let scales = scalingArtwork && tileEdit == nil && factor != 1 && factor.isFinite && factor > 0
        if scales {
            finishPenPath()
            cancelGesture()
            finishSimplifySession()
            finishTraceSession()
            finishShapeBuilder()
            finishEffectSession()
            finishReplicaSession()
            liveShape = nil
        }
        edit("Resize Document", everywhere: true) {
            drawing.size = new
            guard scales else { return }
            let t = Transform.scale(factor, factor).concatenating(.translation(
                (new.width - old.width * factor) / 2, (new.height - old.height * factor) / 2))
            for i in drawing.layers.indices { drawing.layers[i].elements = drawing.layers[i].elements.map { $0.scaled(t) } }
            drawing.settings.guides = drawing.settings.guides?.map { guide in
                RulerGuide(guide.axis, at: guide.axis.position(of: t.apply(Vec2(guide.position, guide.position))))
            }
            drawing.settings.gridSpacing = max(1, drawing.settings.gridSpacing * factor)
        }
        sanitizeReplicaState()
    }

    /// The page chosen for a new drawing. It changes the document, so that it
    /// is saved, but is not something to undo.
    /// Without arguments the page stays as it is.
    public func setUpPage(size: Size2? = nil, units: DocumentUnit? = nil) {
        edit("New Drawing") {
            if let size, size.width.isFinite, size.height.isFinite {
                let clamp = { min(Drawing.maximumDimension, max(Drawing.minimumDimension, $0)) }
                drawing.size = Size2(clamp(size.width), clamp(size.height))
            }
            if let units { drawing.settings.units = units }
            drawing.settings.awaitsSetup = nil
        }
        undoManager.removeAllActions(withTarget: self)
        // So that the undo button learns there is nothing to undo.
        publishOverlay()
    }

    /// Changes view and snapping preferences stored in the document.
    public func updateSettings(_ body: (inout DrawingSettings) -> Void) {
        var settings = drawing.settings
        body(&settings)
        settings.gridSpacing = max(1, settings.gridSpacing)
        guard settings != drawing.settings else { return }
        finishPenPath()
        var viewOnly = drawing.settings
        viewOnly.outlineMode = settings.outlineMode
        if viewOnly == settings {
            let before = snapshot
            drawing.settings = settings
            notify(changes(from: before))
            return
        }
        edit("Change Settings") { drawing.settings = settings }
    }
}
