import Foundation
import InkGeometry
import InkModel

/// State of the drag in progress.
struct Gesture {
    enum Kind {
        case none
        case marquee(initial: Selection)
        case move(duplicate: Bool)
        case nodes(NodeRef, wasSelected: Bool)
        case handle(NodeRef, BezierNode.Handle, BezierNode.Reflection)
        case gradient(ElementID, isEnd: Bool)
        case textWidth(ElementID, left: Bool)
        case textStart(ElementID)
        case shape
        case stroke([Vec2])
        case pen(node: Int)
        case transform(pivot: Vec2)
        case textBox
        /// Acts where it was pressed, once lifted.
        case tap
    }

    var kind: Kind
    var start: Vec2
    var current: Vec2
    var before: Editor.Snapshot
    /// True once the pointer has travelled beyond the tap slop.
    var moved = false
    var starRadius: Double?
    /// The path the pen was extending before this touch.
    var penTarget: ElementID?
}

extension Editor {
    static let tapSlop = 4.0

    public func pointer(_ phase: PointerPhase, _ event: PointerEvent) {
        switch phase {
        case .began: began(event)
        case .moved: moved(event)
        case .ended: ended(event)
        case .cancelled: cancelGesture()
        }
        // A finger has no hover, so the loupe follows the touch itself.
        if tool == .eyedropper { hover(at: phase == .began || phase == .moved ? event.location : nil) }
    }

    public var isDragging: Bool { gesture != nil }

    func cancelGesture() {
        guard let current = gesture else { return }
        gesture = nil
        guides = []
        var change = ChangeSet()
        change.dirty = previewBounds()
        preview = Preview()
        // The pen edits the drawing as soon as it touches down.
        if case .pen = current.kind {
            change.dirty = Rect.union(change.dirty, penPath?.bounds?.expanded(by: defaults.stroke.width * 4 + 4))
            drawing = current.before.drawing
            penTarget = current.penTarget
            change.redrawAll = true
            change.documentChanged = true
            change.layersChanged = true
        }
        // Touching down may already have changed the selection.
        selection = current.before.selection
        change.selectionChanged = true
        notify(change)
    }

    /// Area covered by the uncommitted appearance.
    func previewBounds() -> Rect? {
        let geometry = self.geometry
        return Rect.union(preview.replacements.values.map { geometry.styleBounds(of: $0) }
            + preview.additions.map { geometry.styleBounds(of: $0) })
    }

    private func notifySelection() {
        var change = ChangeSet()
        change.selectionChanged = true
        notify(change)
    }

    // MARK: Began

    private func began(_ event: PointerEvent) {
        cancelGesture()
        var g = Gesture(kind: .none, start: event.location, current: event.location, before: snapshot)
        g.penTarget = penTarget
        switch tool {
        case .select, .groupSelect:
            g.kind = beganSelection(event)
        case .pen:
            beganPen(event, &g)
        case .addAnchor, .scissors, .eyedropper:
            g.kind = .tap
        case .freehand, .closedFreehand, .eraser:
            g.kind = .stroke([event.location])
        case .rectangle, .oval, .star, .polygon, .line, .spiral:
            g.start = snap(event.location)
            g.kind = .shape
        case .text:
            if let pick = pickElement(at: event.location), drawing.find(pick.leaf)?.hasEditableText == true {
                g.kind = .tap
            } else {
                g.start = snap(event.location)
                g.kind = .textBox
            }
        case .scale, .rotate:
            if selection.isEmpty, let pick = pickElement(at: event.location) { select([pick.element]) }
            if let pivot = transformPivot ?? selectionBounds?.center {
                g.kind = .transform(pivot: pivot)
            }
        }
        gesture = g
        publishOverlay()
    }

    private func beganSelection(_ event: PointerEvent) -> Gesture.Kind {
        let extending = event.modifiers.contains(.shift) || event.modifiers.contains(.secondaryTouch)

        if let control = pickControl(at: event.location) {
            switch control.part {
            case .gradientStart: return .gradient(control.leaf, isEnd: false)
            case .gradientEnd: return .gradient(control.leaf, isEnd: true)
            case .textWidth(let left): return .textWidth(control.leaf, left: left)
            case .textStart: return .textStart(control.leaf)
            case .handle(let ref, let handle):
                let reflection = drawing.find(ref.element)?.contours[ref.contour].nodes[ref.node].reflectionMode ?? .independent
                return .handle(ref, handle, reflection)
            case .node(let ref):
                let wasSelected = selection.nodes.contains(ref)
                if !wasSelected {
                    if !extending { selection.nodes = [] }
                    selection.nodes.insert(ref)
                    notifySelection()
                }
                return .nodes(ref, wasSelected: wasSelected)
            case .edge, .fill:
                break
            }
        }

        if let pick = pickElement(at: event.location) {
            let target = tool == .groupSelect ? pick.leaf : pick.element
            if event.tapCount >= 2, drawing.find(pick.leaf)?.hasEditableText == true {
                select([pick.leaf])
                onRequest?(.editText(pick.leaf))
                return .none
            }
            if selection.contains(target) {
                if event.modifiers.contains(.shift) {
                    selection.elements.remove(target)
                    selection.nodes = selection.nodes.filter { $0.element != target }
                    notifySelection()
                    return .none
                }
            } else {
                if !extending { selection.clear() }
                selection.elements.insert(target)
                notifySelection()
            }
            return .move(duplicate: event.modifiers.contains(.option) && event.device == .mouse)
        }

        let initial = selection
        if !extending, !selection.isEmpty {
            selection.clear()
            notifySelection()
        }
        return .marquee(initial: extending ? initial : Selection())
    }

    // MARK: Moved

    private func moved(_ event: PointerEvent) {
        guard var g = gesture else { return }
        g.current = event.location
        if !g.moved, g.current.distance(to: g.start) * viewScale >= Self.tapSlop { g.moved = true }
        // Strokes record every sample, including those within the slop.
        if case .stroke(var points) = g.kind {
            let spacing = tool == .eraser ? 3 / viewScale : 0.5 / viewScale
            if let last = points.last, last.distance(to: event.location) >= spacing {
                points.append(event.location)
                g.kind = .stroke(points)
                gesture = g
                updatePreview(g, event)
            }
            return
        }
        gesture = g
        if g.moved { updatePreview(gesture!, event) }
    }

    /// Recomputes what the drag would produce if it ended here.
    private func updatePreview(_ g: Gesture, _ event: PointerEvent) {
        let stale = previewBounds()
        guides = []
        var next = Preview()
        var selectionChanged = false

        switch g.kind {
        case .none, .tap:
            break
        case .marquee(let initial):
            var rect = Rect(g.start, g.current)
            if event.modifiers.contains(.option) { rect = Rect(g.start * 2 - g.current, g.current) }
            var updated = initial
            let hits = elements(in: rect)
            updated.elements.formUnion(hits)
            updated.nodes.formUnion(nodes(in: rect, of: hits))
            selectionChanged = updated != selection
            selection = updated
        case .move:
            let delta = moveDelta(g, event)
            next = transformPreview(.translation(delta))
            if selection.nodes.isEmpty { next.offset = delta }
            if case .move(true) = g.kind {
                next = Preview()
                next.additions = selectedTopLevel.map { $0.transformed(.translation(delta)) }
            }
        case .nodes(let ref, _):
            guard let element = drawing.find(ref.element) else { break }
            let anchor = element.contours[ref.contour].nodes[ref.node].anchor
            var delta = g.current - g.start
            if event.modifiers.constrains { delta = delta.constrainedTo45Degrees }
            delta = snap(anchor + delta, excluding: [drawing.topLevelID(of: ref.element) ?? ref.element]) - anchor
            next = transformPreview(.translation(delta), nodesOnly: true)
        case .handle(let ref, let handle, let reflection):
            let point = snap(g.current, excluding: [drawing.topLevelID(of: ref.element) ?? ref.element])
            next = replacing(ref.element) { element in
                var contours = element.contours
                let mode = event.modifiers.contains(.option) ? .independent : reflection
                contours[ref.contour].nodes[ref.node] = contours[ref.contour].nodes[ref.node]
                    .movingHandle(handle, to: point, reflection: mode)
                element.setContours(contours)
            }
        case .gradient(let id, let isEnd):
            next = replacing(id) { element in
                guard var style = element.style, let ft = style.fillTransform else { return }
                style.fillTransform = isEnd ? ft.moving(end: g.current) : ft.moving(start: g.current)
                element.style = style
            }
        case .textWidth(let id, let left):
            next = replacing(id) { element in
                guard case .text(var box, let style) = element.content, let inverse = box.transform.inverted() else { return }
                let local = inverse.apply(g.current)
                if left {
                    let width = max(TextBox.minimumWidth, box.width - local.x)
                    box.transform = Transform.translation(box.width - width, 0).concatenating(box.transform)
                    box.width = width
                } else {
                    box.width = max(TextBox.minimumWidth, local.x)
                }
                element.content = .text(box, style)
            }
        case .textStart(let id):
            next = replacing(id) { element in
                guard case .textOnPath(let path, var run, let style) = element.content,
                      let nearest = path.nearest(to: g.current) else { return }
                var offset = 0.0
                for i in 0..<nearest.segment { offset += path.segment(i).length }
                run.startOffset = offset + path.segment(nearest.segment).length(upTo: nearest.t)
                element.content = .textOnPath(path, run, style)
            }
        case .shape:
            if let element = shape(from: g.start, to: snap(g.current), event: event) { next.additions = [element] }
        case .stroke(let points):
            if tool != .eraser, points.count > 1 {
                next.additions = [styled(PathData(points: points, closed: false), fill: tool == .closedFreehand)]
            }
        case .pen(let index):
            next = penPreview(index: index, to: snap(g.current), independent: event.modifiers.contains(.option))
        case .transform(let pivot):
            next = transformPreview(transform(for: g, around: pivot, event: event))
        case .textBox:
            break
        }

        preview = next
        var change = ChangeSet()
        change.dirty = Rect.union(stale, previewBounds())
        change.selectionChanged = true
        if selectionChanged { change.selectionChanged = true }
        notify(change)
    }

    private func moveDelta(_ g: Gesture, _ event: PointerEvent) -> Vec2 {
        var delta = g.current - g.start
        if event.modifiers.constrains { delta = delta.constrainedTo45Degrees }
        let moving = Set(selectedTopLevel.map(\.id))
        guard let bounds = selectionBounds else { return delta }
        let settings = drawing.settings
        if settings.snapToGrid {
            return gridSnap(bounds.origin + delta) - bounds.origin
        }
        if settings.dynamicGuides {
            return guideAdjustment(moving: bounds, by: delta, excluding: moving)
        }
        if settings.snapToPoints || settings.snapToEdges {
            let from = snap(g.start)
            return snap(from + delta, excluding: moving) - from
        }
        return delta
    }

    private func transform(for g: Gesture, around pivot: Vec2, event: PointerEvent) -> Transform {
        let from = g.start - pivot
        let to = g.current - pivot
        if tool == .rotate {
            var angle = to.angle - from.angle
            if event.modifiers.constrains { angle = (angle / (.pi / 4)).rounded() * (.pi / 4) }
            return .rotation(angle, around: pivot)
        }
        var sx = abs(from.x) > 1e-6 ? to.x / from.x : 1
        var sy = abs(from.y) > 1e-6 ? to.y / from.y : 1
        if event.modifiers.constrains {
            let uniform = from.length > 1e-6 ? to.length / from.length : 1
            sx = uniform
            sy = uniform
        }
        // Never collapse to nothing, which could not be undone by dragging back.
        if abs(sx) < 0.01 { sx = sx < 0 ? -0.01 : 0.01 }
        if abs(sy) < 0.01 { sy = sy < 0 ? -0.01 : 0.01 }
        return .scale(sx, sy, around: pivot)
    }

    /// Replacements for the top-level elements affected by transforming the
    /// selection. Selected anchors move on their own.
    func transformPreview(_ t: Transform, nodesOnly: Bool = false) -> Preview {
        var result = Preview()
        var nodes: [ElementID: Set<NodeRef>] = [:]
        for ref in selection.nodes { nodes[ref.element, default: []].insert(ref) }
        for var top in selectedTopLevel {
            var targets = top.allIDs.intersection(selection.elements)
            if nodesOnly { targets = targets.filter { nodes[$0] != nil } }
            guard !targets.isEmpty else { continue }
            for id in targets {
                top.modify(id) { element in
                    let selected = nodes[id] ?? []
                    let total = element.contours.reduce(0) { $0 + $1.nodes.count }
                    if !selected.isEmpty, nodesOnly || selected.count < total {
                        var contours = element.contours
                        for ref in selected where contours.indices.contains(ref.contour)
                            && contours[ref.contour].nodes.indices.contains(ref.node) {
                            contours[ref.contour].nodes[ref.node] = contours[ref.contour].nodes[ref.node].transformed(t)
                        }
                        element.setContours(contours)
                    } else {
                        element = element.transformed(t)
                    }
                }
            }
            result.replacements[top.id] = top
        }
        return result
    }

    /// A preview that changes one element at any depth.
    private func replacing(_ id: ElementID, _ body: (inout Element) -> Void) -> Preview {
        var result = Preview()
        guard let topID = drawing.topLevelID(of: id), var top = drawing.element(topID) else { return result }
        top.modify(id, body)
        result.replacements[topID] = top
        return result
    }

    /// Writes the preview into the model.
    func applyPreview() {
        for (id, element) in preview.replacements {
            if let position = drawing.position(of: id) { drawing[position] = element }
        }
        preview.replacements = [:]
    }

    // MARK: Ended

    private func ended(_ event: PointerEvent) {
        guard gesture != nil else { return }
        moved(event)
        guard let g = gesture else { return }
        let stale = previewBounds()
        guides = []
        gesture = nil

        switch g.kind {
        case .none, .marquee:
            preview = Preview()
        case .tap:
            var press = event
            press.location = g.start
            tapped(press)
        case .move(let duplicate):
            if g.moved {
                let delta = moveDelta(g, event)
                lastTransform = .translation(delta)
                if duplicate {
                    let copies = preview.additions
                    preview = Preview()
                    var added: Set<ElementID> = []
                    for copy in copies { added.insert(drawing.append(copy)) }
                    selection = Selection(elements: added)
                    commit("Duplicate", from: g.before)
                } else {
                    applyPreview()
                    commit("Move", from: g.before)
                }
            }
        case .nodes(let ref, let wasSelected):
            if g.moved {
                applyPreview()
                commit("Move Anchor", from: g.before)
            } else if wasSelected {
                selection.nodes.remove(ref)
                notifySelection()
            }
        case .handle(let ref, let handle, _):
            if g.moved {
                applyPreview()
                commit("Move Handle", from: g.before)
            } else {
                drawing.modify(ref.element) { element in
                    var contours = element.contours
                    contours[ref.contour] = contours[ref.contour].convertingNode(ref.node, handle: handle)
                    element.setContours(contours)
                }
                commit("Remove Handle", from: g.before)
            }
        case .gradient:
            applyPreview()
            commit("Change Gradient", from: g.before)
        case .textWidth:
            applyPreview()
            commit("Resize Text Box", from: g.before)
        case .textStart:
            applyPreview()
            commit("Move Text", from: g.before)
        case .shape:
            preview = Preview()
            if g.moved, let element = shape(from: g.start, to: snap(g.current), event: event) {
                let id = drawing.append(element)
                selection = Selection(elements: [id])
                commit("Add Shape", from: g.before)
            }
        case .stroke(let points):
            preview = Preview()
            if tool == .eraser {
                erase(along: points, from: g.before)
            } else {
                finishFreehand(points, from: g.before)
            }
        case .pen:
            endPen(before: g.before)
        case .transform(let pivot):
            if g.moved {
                let t = transform(for: g, around: pivot, event: event)
                lastTransform = t
                applyPreview()
                commit(tool == .rotate ? "Rotate" : "Scale", from: g.before)
            } else {
                transformPivot = snap(event.location)
                notifySelection()
            }
        case .textBox:
            createTextBox(from: g.start, to: snap(g.current), dragged: g.moved, before: g.before)
        }

        var change = ChangeSet()
        change.dirty = stale
        change.selectionChanged = true
        notify(change)
    }

    private func tapped(_ event: PointerEvent) {
        switch tool {
        case .addAnchor: tapAddAnchor(event)
        case .scissors: tapScissors(event)
        case .eyedropper: tapEyedropper(event)
        case .text:
            guard let pick = pickElement(at: event.location) else { return }
            select([pick.leaf])
            onRequest?(.editText(pick.leaf))
        default: break
        }
    }

    // MARK: Shapes

    func styled(_ path: PathData, fill: Bool, keepArrows: Bool = false) -> Element {
        var stroke = defaults.activeStroke
        if !keepArrows { stroke = stroke?.withoutArrows }
        var style = Style(fill: fill ? defaults.fill : nil, stroke: stroke)
        if let gradient = style.fill?.gradient, let bounds = path.bounds {
            style.fillTransform = .default(for: bounds, centered: gradient.kind == .radial)
        }
        return Element(content: .path(path, style), opacity: defaults.opacity, blendMode: defaults.blendMode,
                       shadow: defaults.activeShadow)
    }

    private func shape(from start: Vec2, to end: Vec2, event: PointerEvent) -> Element? {
        let constrain = event.modifiers.constrains
        guard start.distance(to: end) > 0.5 / viewScale else { return nil }
        switch tool {
        case .rectangle:
            let rect = PathData.dragRect(from: start, to: end, square: constrain)
            guard !rect.isEmpty else { return nil }
            return styled(.roundedRectangle(rect, cornerRadius: options.cornerRadius), fill: true)
        case .oval:
            let rect = PathData.dragRect(from: start, to: end, square: constrain)
            guard !rect.isEmpty else { return nil }
            return styled(.oval(in: rect), fill: true)
        case .line:
            let target = constrain ? start + (end - start).constrainedTo45Degrees : end
            return styled(.line(from: start, to: target), fill: false, keepArrows: true)
        case .polygon:
            return styled(.polygon(center: start, vertex: end, sides: options.polygonSides), fill: true)
        case .star:
            let outer = start.distance(to: end)
            // A constrained drag keeps the inner radius while the outer one changes.
            if constrain, let previous = gesture?.starRadius {
                options.starInnerRatio = min(2, max(0.05, options.starInnerRatio * previous / outer))
            }
            gesture?.starRadius = outer
            return styled(.star(center: start, tip: end, points: options.starPoints, innerRatio: options.starInnerRatio),
                          fill: true)
        case .spiral:
            return styled(.spiral(center: start, end: end, decay: options.spiralDecay), fill: true)
        default:
            return nil
        }
    }

    // MARK: Freehand

    private func finishFreehand(_ points: [Vec2], from before: Snapshot) {
        var points = points
        let closing = tool == .closedFreehand
        let error = options.smoothing / viewScale
        guard points.count > 1, let bounds = Rect.bounding(points),
              max(bounds.width, bounds.height) * viewScale >= Self.tapSlop else { return }
        if closing, points[0].distance(to: points[points.count - 1]) > error * 2 {
            points.append(points[0])
        }
        guard var path = CurveFit.smoothPath(for: points, error: error, attemptToClose: true) else { return }
        if closing { path = path.closing() }
        let id = drawing.append(styled(path, fill: closing || path.closed))
        selection = Selection(elements: [id])
        commit("Draw", from: before)
    }

    // MARK: Text

    private func createTextBox(from start: Vec2, to end: Vec2, dragged: Bool, before: Snapshot) {
        let rect = Rect(start, end)
        let width = dragged ? max(TextBox.minimumWidth, rect.width) : 200
        let origin = dragged ? rect.origin : start
        let box = TextBox(text: "", fontName: defaults.fontName, fontSize: defaults.fontSize,
                          alignment: defaults.alignment, width: width, transform: .translation(origin))
        let style = Style(fill: defaults.fill == .color(.white) ? .color(.black) : defaults.fill)
        let id = drawing.append(Element(content: .text(box, style), opacity: defaults.opacity,
                                        blendMode: defaults.blendMode, shadow: defaults.activeShadow))
        selection = Selection(elements: [id])
        commit("Add Text", from: before)
        onRequest?(.editText(id))
    }

    // MARK: Eyedropper

    private func tapEyedropper(_ event: PointerEvent) {
        guard let pick = pickElement(at: event.location), let source = drawing.find(pick.leaf) else { return }
        let before = snapshot
        defaults.opacity = source.opacity
        defaults.blendMode = source.blendMode
        defaults.shadowVisible = source.shadow != nil
        if let shadow = source.shadow { defaults.shadow = shadow }
        if let style = source.style {
            defaults.fill = style.fill
            defaults.strokeVisible = style.visibleStroke != nil
            if let stroke = style.stroke { defaults.stroke = stroke }
        }
        if case .text(let box, _) = source.content {
            defaults.fontName = box.fontName
            defaults.fontSize = box.fontSize
            defaults.alignment = box.alignment
        }
        for target in selectedElements where target.id != pick.leaf {
            var element = target
            element.opacity = source.opacity
            element.blendMode = source.blendMode
            element.shadow = source.shadow
            if let style = source.style, var own = element.style {
                own.fillTransform = fillTransform(for: element, fill: style.fill)
                own.fill = style.fill
                own.stroke = style.stroke
                element.style = own
            }
            drawing.modify(target.id) { $0 = element }
        }
        commit("Apply Style", from: before)
        onRequest?(.pickedStyle)
    }
}

extension Element {
    /// Writes contours back into a path, compound path or text on a path.
    mutating func setContours(_ contours: [PathData]) {
        switch content {
        case .path(_, let style):
            if let first = contours.first { content = .path(first, style) }
        case .textOnPath(_, let run, let style):
            if let first = contours.first { content = .textOnPath(first, run, style) }
        case .compoundPath(_, let style):
            content = .compoundPath(contours, style)
        case .text, .image, .group:
            break
        }
    }
}
