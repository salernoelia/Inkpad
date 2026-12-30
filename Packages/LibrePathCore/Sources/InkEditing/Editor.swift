import Foundation
import InkGeometry
import InkModel

/// The editing session for one drawing: selection, tools, commands and undo.
/// Views send it events and commands and render what it publishes.
@MainActor
public final class Editor {
    public internal(set) var drawing: Drawing
    public internal(set) var selection = Selection()
    public var tool: ToolKind = .select {
        didSet {
            guard tool != oldValue else { return }
            transformPivot = nil
            textAwaitingPath = nil
            hovered = Hover()
            finishPenPath()
            cancelGesture()
            var change = ChangeSet()
            swapAreaFill(leaving: oldValue)
            // Object pointers have nothing to do with single points.
            if tool.selectsObjects { selection.nodes = [] }
            change.selectionChanged = true
            notify(change)
            beginReplicaSession()
            if tool == .warp { beginEffectSession() }
            beginShapeBuilder()
        }
    }
    public var options = ToolOptions() {
        didSet { if options != oldValue { reshapeLiveShape() } }
    }
    var liveShape: LiveShape?
    var areaSearch: AreaSearch?
    /// The fill to go back to after filling areas in a stand-in colour.
    var fillBeforeArea: (saved: Fill?, standIn: Fill)?
    public internal(set) var replicaSession: ReplicaSession?
    public internal(set) var guide: SymmetryGuide?
    public internal(set) var tileEdit: TileEdit?
    public internal(set) var guideDrag: GuideDrag?
    /// Guide lines being set out over the page.
    public internal(set) var guideLayout: GuideLayout?
    /// Whether a guide line let go of at a point goes back into its ruler.
    public var discardsGuide: ((RulerGuide.Axis, Vec2) -> Bool)?
    public internal(set) var effectSession: EffectSession?
    /// Shapes being taken apart and put together anew.
    public internal(set) var shapeBuilder: ShapeBuilderSession?
    /// Outlines being redrawn with fewer anchors.
    public internal(set) var simplifySession: SimplifySession?
    /// An image being turned into shapes.
    public internal(set) var traceSession: TraceSession?
    /// The outlines of the traced shapes, while their points are shown.
    var traceOutlines: [PathData] = []
    /// An object with effects whose own outlines are being edited.
    public internal(set) var sourceEdit: ElementID?
    /// The group whose parts are being worked on; everything around it is out of reach.
    public internal(set) var focus: ElementID?
    /// Whether the focused group's parts stand in the drawing as if they were on the layer itself.
    var isUnfolded = false
    public internal(set) var copiedEffects: EffectStack?
    var textSession: TextSession?
    /// A text box waiting to be told which path to run along.
    public internal(set) var textAwaitingPath: ElementID?
    public var defaults = StyleDefaults()
    /// Screen points per document point, so that tolerances feel the same at
    /// every zoom level.
    public var viewScale = 1.0
    public internal(set) var preview = Preview()

    public let textEngine: any TextLayoutEngine
    public let booleanEngine: any PathBooleanEngine

    /// Usually the document's undo manager, so that changes autosave.
    public var undoManager: UndoManager
    /// Called after anything observable changes.
    public var onChange: ((ChangeSet) -> Void)?
    public var onRequest: ((EditorRequest) -> Void)?

    var gesture: Gesture?
    /// Taps add to the selection, or take away from it, as with Shift held.
    public var addsToSelection = false
    var guides: [(Vec2, Vec2)] = []
    var lastTransform: Transform = .identity
    var hovered = Hover()
    var penTarget: ElementID?
    var transformPivot: Vec2?
    var boundsCache = BoundsCache()
    /// Whether views were last told of a preview that replaces objects. They
    /// keep those out of their picture, the whole of a group included.
    private var previewShown = false
    private var interactionStart: Snapshot?
    private var interactionName = ""

    /// The shape drawn last, which still takes the tool's settings until it is
    /// deselected or edited.
    struct LiveShape {
        var id: ElementID
        var tool: ToolKind
        var start: Vec2
        var end: Vec2
        var constrain: Bool
        var contours: [PathData]
    }

    struct Snapshot {
        var drawing: Drawing
        var selection: Selection
    }

    public init(drawing: Drawing, textEngine: any TextLayoutEngine = PlaceholderTextLayoutEngine(),
                booleanEngine: any PathBooleanEngine = UnavailablePathBooleanEngine(),
                undoManager: UndoManager? = nil) {
        self.drawing = drawing
        self.textEngine = textEngine
        self.booleanEngine = booleanEngine
        if let undoManager {
            self.undoManager = undoManager
        } else {
            let own = UndoManager()
            own.groupsByEvent = false
            own.levelsOfUndo = 200
            self.undoManager = own
        }
    }

    /// What is being worked on: the page, or the one tile of a pattern.
    public var canvasBounds: Rect {
        tileEdit.map { Rect(origin: .zero, size: $0.size) } ?? drawing.bounds
    }

    public var geometry: ElementGeometry {
        var result = ElementGeometry(drawing: drawing, textEngine: textEngine, areaEngine: booleanEngine)
        result.source = sourceEdit
        return result
    }

    /// Replaces the document, for instance after it was reverted on disk.
    public func load(_ drawing: Drawing) {
        cancelGesture()
        penTarget = nil
        replicaSession = nil
        guide = nil
        tileEdit = nil
        guideDrag = nil
        guideLayout = nil
        effectSession = nil
        simplifySession = nil
        traceSession = nil
        traceOutlines = []
        shapeBuilder = nil
        sourceEdit = nil
        focus = nil
        textSession = nil
        textAwaitingPath = nil
        preview = Preview()
        self.drawing = drawing
        selection.clear()
        boundsCache.removeAll()
        undoManager.removeAllActions(withTarget: self)
        var change = ChangeSet()
        change.redrawAll = true
        change.selectionChanged = true
        change.layersChanged = true
        change.settingsChanged = true
        notify(change)
    }

    // MARK: Undo

    var snapshot: Snapshot { Snapshot(drawing: drawing, selection: selection) }

    public var canUndo: Bool { undoManager.canUndo }
    public var canRedo: Bool { undoManager.canRedo }

    public func undo() {
        cancelGesture()
        endTextEditing()
        // What is still being set up goes before anything in the drawing does.
        if guideLayout != nil { return finishGuideLayout(apply: false) }
        if simplifySession != nil { return finishSimplifySession(apply: false) }
        if traceSession != nil { return finishTraceSession(apply: false) }
        if shapeBuilder?.touched == true {
            finishShapeBuilder(apply: false)
            return beginShapeBuilder()
        }
        finishShapeBuilder(apply: false)
        if effectSession?.touched == true {
            cancelEffectSession()
            resumeEffectSession()
            return
        }
        cancelEffectSession()
        if undoManager.canUndo { undoManager.undo() }
        beginShapeBuilder()
    }

    public func redo() {
        cancelGesture()
        endTextEditing()
        finishEffectSession()
        finishSimplifySession()
        finishTraceSession()
        finishShapeBuilder()
        if undoManager.canRedo { undoManager.redo() }
        beginShapeBuilder()
    }

    /// Runs `body` as one undoable step. In a focused group it finds the group's parts in place
    /// of the layer's objects, unless it is about the drawing `everywhere`.
    func edit(_ name: String, everywhere: Bool = false, _ body: () -> Void) {
        flushTextSession()
        let before = snapshot
        if everywhere { body() } else { insideFocus(body) }
        commit(name, from: before)
        textSession?.before = snapshot
    }

    func commit(_ name: String, from before: Snapshot) {
        syncTile()
        if let id = textSession?.element, drawing.find(id) == nil { textSession = nil }
        let left = sanitizeFocus()
        sanitizeSelection()
        var change = changes(from: before)
        change.formUnion(left)
        if before.selection.elements != selection.elements { transformPivot = nil }
        if change.documentChanged, interactionStart == nil {
            register(before, name: name)
        }
        notify(change)
        sanitizeEffectState()
        refreshEffectPreview()
        sanitizeSimplifyState()
        sanitizeTraceSession()
        sanitizeShapeBuilder()
    }

    func register(_ before: Snapshot, name: String) {
        if !undoManager.isUndoing, !undoManager.isRedoing { undoManager.beginUndoGrouping() }
        undoManager.registerUndo(withTarget: self) { editor in
            MainActor.assumeIsolated { editor.restore(before, name: name) }
        }
        undoManager.setActionName(name)
        if !undoManager.isUndoing, !undoManager.isRedoing { undoManager.endUndoGrouping() }
    }

    private func restore(_ target: Snapshot, name: String) {
        let current = snapshot
        let outlineMode = drawing.settings.outlineMode
        let isolate = drawing.settings.isolateActiveLayer
        drawing = target.drawing
        drawing.settings.outlineMode = outlineMode
        drawing.settings.isolateActiveLayer = isolate
        selection = target.selection
        sanitizeTileState()
        // Undoing a point does not end the path that is being drawn.
        if let id = penTarget, drawing.find(id)?.path?.closed != false { penTarget = nil }
        let left = sanitizeFocus()
        preview = Preview()
        gesture = nil
        register(current, name: name)
        sanitizeReplicaState()
        sanitizeEffectState()
        textSession = nil
        var change = changes(from: current)
        change.formUnion(left)
        change.selectionChanged = true
        change.toolStateChanged = true
        notify(change)
        refreshReplicaPreview()
        resumeEffectSession()
        beginShapeBuilder()
    }

    /// Groups continuous adjustments, such as dragging a slider, into one step.
    public func beginInteraction(_ name: String) {
        guard interactionStart == nil else { return }
        interactionStart = snapshot
        interactionName = name
    }

    public func endInteraction() {
        guard let start = interactionStart else { return }
        interactionStart = nil
        if start.drawing != drawing { register(start, name: interactionName) }
    }

    func notify(_ change: ChangeSet) {
        guard !change.isEmpty else { return }
        previewShown = !preview.replacements.isEmpty
        onChange?(change)
    }

    // MARK: Change detection

    func changes(from before: Snapshot) -> ChangeSet {
        var change = ChangeSet()
        change.selectionChanged = before.selection != selection
        let old = before.drawing
        guard old != drawing else { return change }
        change.documentChanged = true
        // Content may have moved under the selection chrome.
        change.selectionChanged = true

        if old.settings != drawing.settings {
            change.settingsChanged = true
            change.redrawAll = old.settings.outlineMode != drawing.settings.outlineMode
                || old.settings.isolateActiveLayer != drawing.settings.isolateActiveLayer
        }
        if old.size != drawing.size || old.patterns != drawing.patterns { change.redrawAll = true }
        if old.activeLayerID != drawing.activeLayerID { change.layersChanged = true }

        let oldLayers = Dictionary(uniqueKeysWithValues: old.layers.map { ($0.id, $0) })
        if old.layers.map(\.id) != drawing.layers.map(\.id) {
            change.layersChanged = true
            change.redrawAll = true
        }
        for layer in drawing.layers {
            guard let previous = oldLayers[layer.id] else { continue }
            if previous.name != layer.name || previous.visible != layer.visible || previous.locked != layer.locked
                || previous.opacity != layer.opacity || previous.blendMode != layer.blendMode
                || previous.highlightColor != layer.highlightColor
                || previous.elements.count != layer.elements.count {
                change.layersChanged = true
            }
            if previous.visible != layer.visible || previous.opacity != layer.opacity
                || previous.blendMode != layer.blendMode { change.redrawAll = true }
            guard previous.elements != layer.elements else { continue }
            change.layersChanged = true

            change.dirty = Rect.union(change.dirty, dirtyBounds(from: previous.elements, to: layer.elements))
        }
        return change
    }

    /// What to repaint when the elements `old` of a layer or group became `new`.
    private func dirtyBounds(from old: [Element], to new: [Element]) -> Rect? {
        let geometry = self.geometry
        var remaining: [ElementID: (index: Int, element: Element)] = [:]
        for (i, element) in old.enumerated() { remaining[element.id] = (i, element) }
        var dirty: Rect?
        var lastOldIndex = -1
        for element in new {
            if let match = remaining.removeValue(forKey: element.id) {
                // An element that changed its place in the stack also needs repainting.
                let reordered = match.index < lastOldIndex
                lastOldIndex = max(lastOldIndex, match.index)
                if !reordered {
                    if match.element == element { continue }
                    if !previewShown, let parts = changedParts(from: match.element, to: element) {
                        dirty = Rect.union(dirty, dirtyBounds(from: parts.old, to: parts.new))
                        continue
                    }
                }
                dirty = Rect.union(dirty, paintedBounds(of: match.element, geometry: geometry))
            }
            dirty = Rect.union(dirty, boundsCache.bounds(of: element, geometry: geometry).painted)
        }
        for (_, removed) in remaining {
            dirty = Rect.union(dirty, paintedBounds(of: removed.element, geometry: geometry))
        }
        return dirty
    }

    /// The members of a group of which nothing else changed, if it paints
    /// nothing beyond them. A shadow or effect spreads a change further.
    private func changedParts(from old: Element, to new: Element) -> (old: [Element], new: [Element])? {
        guard old.isGroup, new.isGroup, new.shadow == nil, new.effects == nil,
              let before = old.children, let after = new.children else { return nil }
        var same = old
        same.setChildren(after)
        return same == new ? (before, after) : nil
    }

    /// Painted bounds of an element as it was, from the cache where that cannot be out of date.
    private func paintedBounds(of element: Element, geometry: ElementGeometry) -> Rect? {
        element.isPlain ? boundsCache.bounds(of: element, geometry: geometry).painted : geometry.styleBounds(of: element)
    }

    // MARK: Selection

    /// Drops selection entries that no longer exist or cannot be edited.
    func sanitizeSelection() {
        guard !selection.isEmpty || !selection.nodes.isEmpty else { return }
        var valid: Set<ElementID> = []
        for layer in drawing.workingLayers where layer.isEditable
            && (!drawing.settings.isolateActiveLayer || layer.id == drawing.activeLayerID) {
            for element in layer.elements {
                if selection.elements.contains(element.id) { valid.insert(element.id) }
                if element.children != nil { valid.formUnion(element.allIDs.intersection(selection.elements)) }
            }
        }
        selection.elements = valid
        if !selection.nodes.isEmpty {
            // Anchors of a group's members can be selected along with the group.
            let owners = valid.reduce(into: valid) { $0.formUnion(drawing.find($1)?.allIDs ?? []) }
            selection.nodes = selection.nodes.filter { ref in
                guard owners.contains(ref.element), let element = drawing.find(ref.element) else { return false }
                let contours = element.contours
                return contours.indices.contains(ref.contour) && contours[ref.contour].nodes.indices.contains(ref.node)
            }
        }
    }

    /// The element itself, or what a group is made of.
    func leaves(_ element: Element) -> [Element] {
        element.children?.flatMap(leaves) ?? [element]
    }

    /// Whether anchors are drawn, and can be grabbed, for these elements.
    func showsAnchors(_ elements: [Element]) -> Bool {
        !tool.selectsObjects && elements.flatMap(leaves).reduce(0) { sum, leaf in
            sum + leaf.contours.reduce(0) { $0 + $1.nodes.count }
        } <= Self.anchorLimit
    }

    /// What controls and chrome should show as selected.
    public var displayedSelection: Selection {
        // A finger that has not moved yet may be the first of a pinch, so the
        // old selection stays up until it moves or lifts.
        if let gesture, gesture.touch, !gesture.moved, tool.isSelection { return gesture.before.selection }
        return selection
    }

    /// Selected elements, back to front.
    public var selectedElements: [Element] { elements(of: selection) }

    func elements(of selection: Selection) -> [Element] {
        guard !selection.isEmpty else { return [] }
        var result: [Element] = []
        func visit(_ element: Element) {
            if selection.contains(element.id) {
                result.append(element)
            } else {
                element.children?.forEach(visit)
            }
        }
        for layer in drawing.layers { layer.elements.forEach(visit) }
        return result
    }

    /// The top-level elements that are selected or contain the selection. In a focused group its
    /// parts take their place.
    var selectedTopLevel: [Element] {
        holdingSelection(reachableLayers.flatMap(\.elements))
    }

    /// The same by the drawing's own top level, whatever is focused.
    var selectedRoots: [Element] { holdingSelection(drawing.layers.flatMap(\.elements)) }

    private func holdingSelection(_ elements: [Element]) -> [Element] {
        guard !selection.isEmpty else { return [] }
        return elements.filter {
            selection.contains($0.id) || ($0.children != nil && !$0.allIDs.isDisjoint(with: selection.elements))
        }
    }

    public var singleSelection: Element? {
        selection.count == 1 ? drawing.find(selection.elements.first!) : nil
    }

    public var selectionBounds: Rect? { bounds(of: selectedElements) }

    /// Geometric bounds of objects in the drawing, remembered while they stay as they are.
    func bounds(of elements: [Element]) -> Rect? {
        let geometry = self.geometry
        var result: Rect?
        for element in elements {
            result = Rect.union(result, boundsCache.geometricBounds(of: element, geometry: geometry))
        }
        return result
    }

    /// Layers whose contents can be touched.
    var editableLayers: [InkLayer] {
        reachableLayers.filter {
            $0.isEditable && (!drawing.settings.isolateActiveLayer || $0.id == drawing.activeLayerID)
        }
    }

    public func select(_ ids: Set<ElementID>, extending: Bool = false) {
        finishSimplifySession()
        finishTraceSession()
        finishShapeBuilder()
        defer { beginShapeBuilder() }
        let before = selection
        selection.elements = extending ? selection.elements.union(ids) : ids
        selection.nodes = extending ? selection.nodes : []
        var change = sanitizeFocus()
        sanitizeSelection()
        if selection != before || !change.isEmpty {
            change.selectionChanged = true
            notify(change)
        }
    }

    public func selectNodes(_ nodes: Set<NodeRef>) {
        finishSimplifySession()
        finishTraceSession()
        selection.nodes = nodes
        selection.elements.formUnion(nodes.map(\.element))
        var change = ChangeSet()
        change.selectionChanged = true
        notify(change)
    }
}
