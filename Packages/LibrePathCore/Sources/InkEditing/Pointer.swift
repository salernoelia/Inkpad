import Foundation
import InkGeometry
import InkModel

/// State of the drag in progress.
struct Gesture {
    enum Kind {
        case none
        case marquee(initial: Selection)
        /// A lasso or selection line. `under` is taken if it was only a tap.
        case sweep([Vec2], initial: Selection, under: ElementID?)
        case move(duplicate: Bool)
        case nodes(NodeRef, wasSelected: Bool)
        case handle(NodeRef, BezierNode.Handle, BezierNode.Reflection)
        case gradient(ElementID, isEnd: Bool)
        case textWidth(ElementID, left: Bool)
        case textStart(ElementID)
        /// Resizing about the corner that stays put.
        case frameScale(anchor: Vec2, corner: Vec2)
        /// Stretching one way, from the opposite side. `reach` runs to the side.
        case frameStretch(anchor: Vec2, reach: Vec2)
        case frameRotate(center: Vec2)
        case shape
        case stroke([StrokeSample])
        /// Widening a stroke at one of its stops.
        case width(WidthDrag)
        /// Areas of overlapping shapes, in the order the pointer passed them.
        case build([Int], removes: Bool)
        /// Picking areas to fill, along the way the finger goes.
        case area(last: Vec2)
        case pen(node: Int)
        case transform(pivot: Vec2)
        case textBox
        case textPath(ElementID)
        case replica(ReplicaHandle, Replicator)
        case tile(ElementID, TileHandle)
        case effect(EffectHandle, EffectStack)
        /// Keeps what is being set up in the bar, unless it turns out to be a pinch.
        case closeSession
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
    /// True for a finger, as opposed to a mouse or Pencil.
    var touch = false
    /// True for a stylus, which knows how hard it is pressed.
    var stylus = false
    /// How far a drag over areas has been followed.
    var passed: Vec2?
    /// The path the pen was extending before this touch.
    var penTarget: ElementID?
    /// The freehand stroke as a view draws it itself.
    var live: LiveStroke?
}

extension Editor {
    static let tapSlop = 4.0

    public func pointer(_ phase: PointerPhase, _ event: PointerEvent) {
        if guideDrag != nil {
            gesture = nil
            switch phase {
            case .began: cancelGuide()
            case .moved: return moveGuide(to: event.location)
            case .ended:
                moveGuide(to: event.location)
                return dropGuide()
            case .cancelled: return cancelGuide()
            }
        }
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

    /// Whether the pointer has gone further than a tap would.
    public var isMoving: Bool { gesture?.moved == true }

    func cancelGesture() {
        guard let current = gesture else { return }
        gesture = nil
        areaSearch = nil
        guides = []
        var change = ChangeSet()
        change.dirty = previewBounds()
        preview = Preview()
        if case .replica(_, let original) = current.kind {
            replicaSession?.replicator = original
            if replicaSession?.isGuide == true { guide?.replicator = original }
            refreshReplicaPreview()
        }
        if effectSession != nil {
            if case .effect(_, let original) = current.kind { effectSession?.stack = original }
            refreshEffectPreview()
        }
        refreshSimplifyPreview()
        refreshTracePreview()
        refreshBuilderPreview()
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
        let rigid = preview.rigidTransform
        return Rect.union(preview.replacements.map { id, element in
            rigid.flatMap { carriedBounds(of: id, by: $0, geometry: geometry) } ?? geometry.styleBounds(of: element)
        } + preview.additions.map { geometry.styleBounds(of: $0) })
    }

    /// What a moved or turned object covers, from what it covered at rest, so
    /// that nothing is measured again with every step. Turned it may be larger
    /// than needed. Nil when only measuring will do.
    private func carriedBounds(of id: ElementID, by t: Transform, geometry: ElementGeometry) -> Rect? {
        let turns = t.b != 0 || t.c != 0
        guard turns || (t.a == 1 && t.d == 1), selection.elements.contains(id),
              let element = drawing.element(id), element.isPlain,
              element.children == nil || element.allIDs.intersection(selection.elements) == [id],
              let painted = boundsCache.bounds(of: element, geometry: geometry).painted else { return nil }
        // Shadows fall the same way however the object is turned.
        return turns ? t.apply(painted).expanded(by: element.shadowReach) : painted.offsetBy(Vec2(t.tx, t.ty))
    }

    func notifySelection() {
        var change = ChangeSet()
        change.selectionChanged = true
        notify(change)
    }

    // MARK: Began

    private func began(_ event: PointerEvent) {
        cancelGesture()
        var g = Gesture(kind: .none, start: event.location, current: event.location, before: snapshot)
        g.penTarget = penTarget
        g.touch = event.device == .touch
        g.stylus = event.device == .pencil
        if simplifySession != nil || traceSession != nil {
            g.kind = .closeSession
            gesture = g
            return
        }
        // Placed on release, so that panning to find the path does not count.
        if let text = textAwaitingPath {
            g.kind = .textPath(text)
            gesture = g
            return
        }
        // Nothing new goes into a layer that cannot then be touched.
        if tool.draws, !drawing.activeLayer.isEditable {
            onRequest?(.explainBlockedLayer)
            return
        }
        switch tool {
        case .select, .lassoSelect, .lineSelect:
            g.kind = beganSelection(event)
        case .directSelect:
            g.kind = beganPointSelection(event)
        case .pen:
            beganPen(event, &g)
        case .addAnchor, .scissors, .eyedropper:
            g.kind = .tap
        case .freehand, .closedFreehand, .eraser:
            g.kind = .stroke([StrokeSample(event)])
        case .width:
            g.kind = beganWidth(event)
        case .shapeBuilder:
            g.kind = beganBuilding(event)
        case .areaFill:
            areaSearch = areaSearchOfDrawing()
            areaSearch?.take(at: event.location)
            g.kind = .area(last: event.location)
        case .rectangle, .oval, .star, .polygon, .line, .spiral:
            g.start = snap(event.location)
            g.kind = .shape
            liveShape = nil
        case .text:
            if let pick = pickElement(at: event.location), drawing.find(pick.leaf)?.hasEditableText == true {
                g.kind = .tap
            } else if !drawing.activeLayer.isEditable {
                onRequest?(.explainBlockedLayer)
                return
            } else {
                g.start = snap(event.location)
                g.kind = .textBox
            }
        case .mirror, .repeating:
            if let handle = pickReplicaHandle(at: event.location), let session = replicaSession {
                g.kind = .replica(handle, session.replicator)
            } else {
                g.kind = .tap
            }
        case .warp:
            if let handle = pickEffectHandle(at: event.location), let session = effectSession {
                if event.tapCount >= 2 {
                    resetEffect(handle)
                    g.kind = .none
                } else {
                    g.kind = .effect(handle, session.stack)
                }
            } else {
                g.kind = .tap
            }
        case .scale, .rotate:
            if let part = pickControl(at: event.location)?.part, let kind = frameGesture(part) {
                g.kind = kind
                break
            }
            if selection.isEmpty, let pick = pickElement(at: event.location) { select([pick.element]) }
            if let pivot = transformPivot ?? selectionBounds?.center {
                g.kind = .transform(pivot: pivot)
            }
        }
        gesture = g
        publishOverlay()
    }

    private func frameGesture(_ part: PickPart) -> Gesture.Kind? {
        guard let frame = transformFrame() else { return nil }
        let outline = frame.outline
        switch part {
        case .frameCorner(let i):
            return .frameScale(anchor: outline[(i + 2) % 4], corner: outline[i])
        case .frameSide(let i):
            let side = Vec2.midpoint(outline[i], outline[(i + 1) % 4])
            let opposite = Vec2.midpoint(outline[(i + 2) % 4], outline[(i + 3) % 4])
            return .frameStretch(anchor: opposite, reach: side - opposite)
        case .frameRotate:
            return .frameRotate(center: Vec2.midpoint(outline[0], outline[2]))
        default:
            return nil
        }
    }

    private func beganSelection(_ event: PointerEvent) -> Gesture.Kind {
        let toggling = addsToSelection || event.modifiers.contains(.shift)
        let extending = toggling || event.modifiers.contains(.secondaryTouch)

        if let control = pickControl(at: event.location) {
            switch control.part {
            case .tile(let handle): return .tile(control.leaf, handle)
            case .gradientStart: return .gradient(control.leaf, isEnd: false)
            case .gradientEnd: return .gradient(control.leaf, isEnd: true)
            case .textWidth(let left): return .textWidth(control.leaf, left: left)
            case .textStart: return .textStart(control.leaf)
            case .frameCorner, .frameSide, .frameRotate:
                if let kind = frameGesture(control.part) { return kind }
            // Anchors are the point pointer's business.
            case .node, .handle, .edge, .fill:
                break
            }
        }

        if event.tapCount >= 2 { changeFocus(at: event.location) }
        if let pick = pickElement(at: event.location) {
            // Inside the guide's replica, its objects are picked one by one.
            let entered = guide?.element == pick.element
            let target = entered ? pick.leaf : pick.element
            if event.tapCount >= 2, keyTile.map({ PathData(points: $0.corners, closed: true).contains(event.location) }) == true {
                editTile()
                return .none
            }
            if event.tapCount >= 2, drawing.find(pick.leaf)?.hasEditableText == true {
                select([pick.leaf])
                onRequest?(.editText(pick.leaf))
                return .none
            }
            if event.tapCount >= 2, let owner = effectOwner(of: pick.leaf), owner != sourceEdit {
                editSource(owner)
                return .none
            }
            if event.tapCount >= 2, tool == .select, pickContour(pick, at: event.location) { return .none }
            if selection.contains(target) {
                if toggling {
                    selection.elements.remove(target)
                    let removed = drawing.find(target)?.allIDs ?? [target]
                    selection.nodes = selection.nodes.filter { !removed.contains($0.element) }
                    notifySelection()
                    return .none
                }
            } else if tool != .select {
                // A stroke may start anywhere; only what is selected gets dragged.
                return .sweep([event.location], initial: extending ? selection : Selection(), under: target)
            } else {
                if !extending { selection.clear() }
                selection.elements.insert(target)
                notifySelection()
            }
            return .move(duplicate: event.modifiers.contains(.option) && event.device == .mouse)
        }

        if tool == .select, !extending, let index = guideIndex(at: event.location) {
            beginGuideMove(index, at: event.location)
            return .none
        }

        let initial = selection
        if !extending, !selection.isEmpty {
            selection.clear()
            notifySelection()
        }
        let kept = extending ? initial : Selection()
        if tool != .select { return .sweep([event.location], initial: kept, under: nil) }
        return .marquee(initial: kept)
    }

    /// A double tap goes into the group under it, one level at a time, and beside the focused
    /// group back out.
    private func changeFocus(at point: Vec2) {
        guard let pick = pickElement(at: point) else { return leaveFocus(towards: point) }
        // The guide's own mirror is always open.
        guard pick.leaf != pick.element, guide?.element != pick.element else { return }
        // Effects come off first, by the double tap on what has them.
        guard pick.element == sourceEdit || drawing.find(pick.element)?.effects?.isActive != true else { return }
        enter(pick.element)
    }

    /// The outlines of a compound path are not objects, so one is taken by all of its points.
    private func pickContour(_ pick: Pick, at point: Vec2) -> Bool {
        guard case .compoundPath(let contours, _)? = drawing.find(pick.leaf)?.content, contours.count > 1 else { return false }
        let index: Int
        if case .edge(let contour, _, _) = pick.part {
            index = contour
        } else {
            let around = contours.indices.filter { contours[$0].contains(point) }
            func area(_ i: Int) -> Double { contours[i].bounds.map { $0.width * $0.height } ?? 0 }
            guard let nearest = around.min(by: { area($0) < area($1) }) else { return false }
            index = nearest
        }
        tool = .directSelect
        selection = Selection(elements: [pick.leaf])
        selection.nodes = Set(contours[index].nodes.indices.map { NodeRef(element: pick.leaf, contour: index, node: $0) })
        notifySelection()
        return true
    }

    /// The outlined pointer: anchors and their handles. Nothing is let go of
    /// on touching down, so that points can be gathered one tap after another.
    private func beganPointSelection(_ event: PointerEvent) -> Gesture.Kind {
        if let control = pickControl(at: event.location) {
            switch control.part {
            case .tile(let handle): return .tile(control.leaf, handle)
            case .gradientStart: return .gradient(control.leaf, isEnd: false)
            case .gradientEnd: return .gradient(control.leaf, isEnd: true)
            case .textWidth(let left): return .textWidth(control.leaf, left: left)
            case .textStart: return .textStart(control.leaf)
            case .handle(let ref, let handle):
                let reflection = drawing.find(ref.element)?.contours[ref.contour].nodes[ref.node].reflectionMode ?? .independent
                return .handle(ref, handle, reflection)
            case .node(let ref):
                return .nodes(ref, wasSelected: selection.nodes.contains(ref))
            case .frameCorner, .frameSide, .frameRotate, .edge, .fill:
                break
            }
        }
        if event.tapCount >= 2, let leaf = pickElement(at: event.location)?.leaf, let owner = effectOwner(of: leaf),
           owner != sourceEdit {
            editSource(owner)
            return .none
        }
        if event.tapCount >= 2, focus != nil, pickElement(at: event.location) == nil { leaveFocus(towards: event.location) }
        // A point of a path that is not selected yet is taken straight away.
        if let pick = pickElement(at: event.location), let ref = anchor(of: pick.leaf, near: event.location) {
            selection.elements.insert(pick.element)
            notifySelection()
            return .nodes(ref, wasSelected: false)
        }
        return .marquee(initial: selection)
    }

    private func anchor(of id: ElementID, near point: Vec2) -> NodeRef? {
        guard let element = drawing.find(id) else { return nil }
        let reach = Self.nodeTolerance / 2 / viewScale
        let placement = self.placement(of: id)
        func distance(_ ref: NodeRef) -> Double {
            placement.place(element.contours[ref.contour].nodes[ref.node])?.anchor.distance(to: point) ?? .infinity
        }
        return nodes(of: [id]) { $0.distance(to: point) <= reach }.min { distance($0) < distance($1) }
    }

    /// Adds every anchor inside `rect`, whichever path it belongs to.
    private func pointsSelection(_ initial: Selection, in rect: Rect) -> Selection {
        var result = initial
        for id in elements(in: rect) {
            guard let element = drawing.find(id) else { continue }
            let found = nodes(of: Set(leaves(element).map(\.id)), where: rect.contains)
            guard !found.isEmpty else { continue }
            result.elements.insert(id)
            result.nodes.formUnion(found)
        }
        return result
    }

    /// A tap that hit no anchor: on a path it shows that path's points, and on
    /// empty canvas it lets everything go. `adding` keeps what is picked.
    private func tappedBetweenPoints(_ point: Vec2, adding: Bool) {
        let before = selection
        if let pick = pickElement(at: point) {
            if !adding {
                if !selection.contains(pick.element) { selection.clear() }
                selection.nodes = []
            }
            selection.elements.insert(pick.element)
        } else if !adding {
            selection.clear()
        }
        if selection != before { notifySelection() }
    }

    // MARK: Moved

    private func moved(_ event: PointerEvent) {
        guard var g = gesture else { return }
        g.current = event.location
        if !g.moved, g.current.distance(to: g.start) * viewScale >= Self.tapSlop { g.moved = true }
        // Strokes record every sample, including those within the slop.
        if case .stroke(var samples) = g.kind {
            let spacing = tool == .eraser ? 3 / viewScale : 0.5 / viewScale
            if let last = samples.last, last.point.distance(to: event.location) >= spacing {
                // Let go of the other holders, so that the samples are not copied.
                gesture = nil
                g.kind = .none
                samples.append(StrokeSample(event))
                g.kind = .stroke(samples)
                if let live = g.live {
                    if keepsLiveStroke(live) {
                        live.append(StrokeSample(event))
                        gesture = g
                        return notifyLiveStroke(live)
                    }
                    g.live = nil
                }
                gesture = g
                updatePreview(g, event)
            }
            return
        }
        if case .build(let picked, let removes) = g.kind {
            let next = passed(picked, from: g.passed ?? g.start, to: event.location)
            g.passed = event.location
            g.kind = .build(next, removes: removes)
            gesture = g
            if next != picked {
                onRequest?(.tick)
                publishOverlay()
            }
            return
        }
        if case .area(let last) = g.kind {
            let steps = max(1, Int(last.distance(to: event.location) * viewScale / 4))
            for i in 1...steps {
                areaSearch?.take(at: last + (event.location - last) * (Double(i) / Double(steps)))
            }
            g.kind = .area(last: event.location)
        }
        if case .sweep(var points, let initial, let under) = g.kind,
           let last = points.last, last.distance(to: event.location) * viewScale >= 4 {
            points.append(event.location)
            g.kind = .sweep(points, initial: initial, under: under)
        }
        gesture = g
        if g.moved { updatePreview(gesture!, event) }
    }

    /// The selection after a drag over `hits`, by an object pointer.
    private func dragged(_ initial: Selection, _ hits: Set<ElementID>) -> Selection {
        var result = initial
        result.elements.formUnion(hits)
        result.nodes = []
        return result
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
        case .closeSession, .build:
            return
        case .area:
            next.additions = (areaSearch?.found ?? []).map {
                var element = areaElement($0.region)
                element.opacity = 0.6
                return element
            }
        case .marquee(let initial):
            var rect = Rect(g.start, g.current)
            if event.modifiers.contains(.option) { rect = Rect(g.start * 2 - g.current, g.current) }
            let updated = tool == .directSelect
                ? pointsSelection(initial, in: rect) : dragged(initial, elements(in: rect))
            selectionChanged = updated != selection
            selection = updated
        case .sweep(let points, let initial, _):
            var updated = initial
            if let sweep = Sweep(points + [g.current], closed: tool == .lassoSelect) {
                updated = dragged(initial, elements(in: sweep))
            }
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
            // Dragging a point that was not picked moves that one alone.
            if !selection.nodes.contains(ref) {
                selection.nodes = [ref]
                selectionChanged = true
            }
            guard let element = drawing.find(ref.element) else { break }
            let node = element.contours[ref.contour].nodes[ref.node]
            // Under an effect, what follows the finger is the anchor as it shows.
            let anchor = placement(of: ref.element, in: drawing.locate(ref.element).map { drawing[$0.position] })
                .place(node)?.anchor ?? node.anchor
            var delta = g.current - g.start
            if event.modifiers.constrains { delta = delta.constrainedTo45Degrees }
            delta = snap(anchor + delta, excluding: [drawing.topLevelID(of: ref.element) ?? ref.element]) - anchor
            next = transformPreview(.translation(delta), nodesOnly: true)
        case .handle(let ref, let handle, let reflection):
            let shown = snap(g.current, excluding: [drawing.topLevelID(of: ref.element) ?? ref.element])
            guard let node = drawing.find(ref.element)?.contours[ref.contour].nodes[ref.node] else { break }
            let point = placement(of: ref.element, in: drawing.locate(ref.element).map { drawing[$0.position] })
                .source(of: shown, near: node)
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
        case .frameScale(let anchor, let corner):
            next = framePreview(resize(g, about: anchor, corner: corner))
        case .frameStretch(let anchor, let reach):
            next = framePreview(stretch(g, about: anchor, reach: reach))
        case .frameRotate(let center):
            next = framePreview(turn(g, about: center, event))
        case .shape:
            if let element = shape(from: g.start, to: snap(g.current), event: event) {
                next.additions = mirrored([element])
            }
        case .width(let drag):
            next = widthPreview(drag, g, event)
        case .stroke(let samples):
            if tool != .eraser, samples.count > 1 {
                next.additions = mirrored([freehand(PathData(points: samples.map(\.point), closed: false), samples,
                                                    stylus: g.stylus, fill: tool == .closedFreehand)])
            }
        case .replica(let handle, let original):
            guard var session = replicaSession else { break }
            session.replicator = replicator(dragging: handle, of: original, from: g.start, to: g.current,
                                            constrain: event.modifiers.constrains)
            session.touched = true
            replicaSession = session
            if session.isGuide { guide?.replicator = session.replicator }
            if let id = session.existing {
                next = replacing(id) { $0.replicator = session.replicator }
            } else {
                let sources = session.sources.compactMap { drawing.find($0) }
                next.additions = session.replicator.transforms.dropFirst().reversed().flatMap { t in
                    sources.map { $0.transformed(t) }
                }
            }
        case .tile(let id, let handle):
            next = replacing(id) { element in
                element = dragTile(handle, of: element, from: g.start, to: g.current,
                                   constrain: event.modifiers.constrains)
            }
        case .effect(let handle, let original):
            guard var session = effectSession,
                  let kind = effectKind(dragging: handle, from: original, start: g.start, to: g.current,
                                        constrain: event.modifiers.constrains) else {
                next = preview
                break
            }
            session.setKind(kind)
            session.touched = true
            effectSession = session
            next = effectPreview(session)
        case .pen(let index):
            next = penPreview(index: index, to: snap(g.current), independent: event.modifiers.contains(.option))
        case .transform(let pivot):
            let t = transform(for: g, around: pivot, event: event)
            next = transformPreview(t)
            if selection.nodes.isEmpty { next.transform = t }
        case .textBox, .textPath:
            break
        }

        preview = next
        var change = ChangeSet()
        change.dirty = Rect.union(stale, previewBounds())
        change.selectionChanged = true
        if selectionChanged { change.selectionChanged = true }
        // The bar shows the value being dragged.
        if case .effect = g.kind { change.toolStateChanged = true }
        notify(change)
    }

    private func framePreview(_ t: Transform) -> Preview {
        var result = transformPreview(t)
        result.transform = t
        return result
    }

    /// Keeps proportions: the drag is measured along the line from the fixed
    /// corner to the one being pulled.
    private func resize(_ g: Gesture, about anchor: Vec2, corner: Vec2) -> Transform {
        let from = corner - anchor
        guard from.lengthSquared > 0 else { return .identity }
        // Never so small that the corners cannot be told apart again.
        let smallest = 12 / viewScale / from.length
        let factor = max(smallest, (from + g.current - g.start).dot(from) / from.lengthSquared)
        return .scale(factor, factor, around: anchor)
    }

    private func stretch(_ g: Gesture, about anchor: Vec2, reach: Vec2) -> Transform {
        let length = reach.length
        guard length > 0 else { return .identity }
        let factor = max(12 / viewScale / length, 1 + (g.current - g.start).dot(reach) / (length * length))
        return Transform.rotation(-reach.angle, around: anchor)
            .concatenating(.scale(factor, 1, around: anchor))
            .concatenating(.rotation(reach.angle, around: anchor))
    }

    private func turn(_ g: Gesture, about center: Vec2, _ event: PointerEvent) -> Transform {
        var angle = (g.current - center).angle - (g.start - center).angle
        // Settles on upright positions; Shift steps by fifteen degrees.
        if event.modifiers.constrains {
            angle = (angle / (.pi / 12)).rounded() * (.pi / 12)
        } else {
            let quarter = (angle / (.pi / 2)).rounded() * (.pi / 2)
            if abs(angle - quarter) < 0.05 { angle = quarter }
        }
        return .rotation(angle, around: center)
    }

    private func moveDelta(_ g: Gesture, _ event: PointerEvent) -> Vec2 {
        var delta = g.current - g.start
        if event.modifiers.constrains { delta = delta.constrainedTo45Degrees }
        let moving = Set(selectedTopLevel.map(\.id))
        guard let bounds = selectionBounds else { return delta }
        let settings = drawing.settings
        if settings.snapToGrid {
            return onGuides(moving: bounds, by: delta, else: gridSnap(bounds.origin + delta) - bounds.origin)
        }
        if settings.dynamicGuides {
            let ruled = onGuides(moving: bounds, by: delta, else: delta)
            // Lines placed by hand come before those found on the way.
            return ruled != delta ? ruled : guideAdjustment(moving: bounds, by: delta, excluding: moving)
        }
        if settings.snapToPoints || settings.snapToEdges {
            let from = snap(g.start)
            return onGuides(moving: bounds, by: delta, else: snap(from + delta, excluding: moving) - from)
        }
        return onGuides(moving: bounds, by: delta, else: delta)
    }

    private func transform(for g: Gesture, around pivot: Vec2, event: PointerEvent) -> Transform {
        let from = g.start - pivot
        let to = g.current - pivot
        if tool == .rotate {
            var angle = to.angle - from.angle
            if event.modifiers.constrains { angle = (angle / (.pi / 4)).rounded() * (.pi / 4) }
            return .rotation(angle, around: pivot)
        }
        // Away from the pivot grows, towards it shrinks. It keeps proportions
        // and never mirrors; the sides of the box stretch one way. A least
        // reach keeps a drag that starts by the pivot from racing.
        let reach = max(from.length, 60 / viewScale)
        let factor = max(0.01, 1 + (to.length - from.length) / reach)
        return .scale(factor, factor, around: pivot)
    }

    /// Replacements for the top-level elements affected by transforming the
    /// selection. Selected anchors move on their own.
    func transformPreview(_ t: Transform, nodesOnly: Bool = false) -> Preview {
        var result = Preview()
        var nodes: [ElementID: Set<NodeRef>] = [:]
        for ref in selection.nodes { nodes[ref.element, default: []].insert(ref) }
        for var top in selectedRoots {
            var targets = top.allIDs.intersection(selection.elements)
            // Selected anchors may belong to members of a selected group.
            if nodesOnly { targets = top.allIDs.filter { nodes[$0] != nil } }
            guard !targets.isEmpty else { continue }
            for id in targets {
                let placement = nodes[id] == nil ? .plain : self.placement(of: id, in: top)
                top.modify(id) { element in
                    let selected = nodes[id] ?? []
                    let total = element.contours.reduce(0) { $0 + $1.nodes.count }
                    if !selected.isEmpty, nodesOnly || selected.count < total {
                        var contours = element.contours
                        for ref in selected where contours.indices.contains(ref.contour)
                            && contours[ref.contour].nodes.indices.contains(ref.node) {
                            contours[ref.contour].nodes[ref.node] = placement.moving(contours[ref.contour].nodes[ref.node], by: t)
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
    func replacing(_ id: ElementID, _ body: (inout Element) -> Void) -> Preview {
        var result = Preview()
        guard let topID = drawing.topLevelID(of: id), var top = drawing.element(topID) else { return result }
        top.modify(id, body)
        result.replacements[topID] = top
        return result
    }

    /// Writes the preview into the model.
    func applyPreview() {
        for (id, element) in preview.replacements {
            if let position = drawing.position(of: id) {
                drawing[position] = element
            } else if isUnfolded, let focus, let parts = element.find(focus)?.children {
                drawing.layers[drawing.activeLayerIndex].elements = parts
            }
        }
        preview.replacements = [:]
        // The model has moved now, so chrome must not move it again.
        preview.offset = nil
        preview.transform = nil
    }

    // MARK: Ended

    private func ended(_ event: PointerEvent) {
        guard gesture != nil else { return }
        moved(event)
        guard let g = gesture else { return }
        if case .closeSession = g.kind {
            gesture = nil
            finishTraceSession()
            return finishSimplifySession()
        }
        if case .build(let picked, let removes) = g.kind {
            gesture = nil
            return endBuilding(picked, removes: removes)
        }
        let stale = previewBounds()
        guides = []
        gesture = nil

        switch g.kind {
        case .none, .closeSession, .build:
            preview = Preview()
        case .marquee:
            preview = Preview()
            if !g.moved, tool == .directSelect {
                tappedBetweenPoints(g.start, adding: addsToSelection || !event.modifiers.isDisjoint(with: .shift))
            }
        case .sweep(_, let initial, let under):
            preview = Preview()
            if !g.moved, let under {
                selection = initial
                selection.elements.insert(under)
                notifySelection()
            }
        case .replica:
            // A new replica stays a preview until it is applied.
            if g.moved, replicaSession?.existing != nil {
                applyPreview()
                commit(replicaSession?.replicator.isSymmetry == true ? "Change Mirror" : "Change Repeat", from: g.before)
            }
            publishToolState()
        case .effect:
            // Stays a preview until the session ends.
            refreshEffectPreview()
        case .tile(let id, let handle):
            if g.moved {
                applyPreview()
                commit("Change Pattern", from: g.before)
                let style = drawing.find(id)?.style
                if handle == .brush { defaults.stroke.brush = style?.stroke?.brush } else if let fill = style?.fill { defaults.fill = fill }
            }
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
                    insideFocus { for copy in copies { added.insert(drawing.append(copy)) } }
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
            } else {
                if wasSelected { selection.nodes.remove(ref) } else { selection.nodes.insert(ref) }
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
        case .frameScale, .frameStretch:
            if g.moved {
                applyPreview()
                commit("Resize", from: g.before)
            }
        case .frameRotate:
            if g.moved {
                applyPreview()
                commit("Rotate", from: g.before)
            }
        case .shape:
            preview = Preview()
            let end = snap(g.current)
            if g.moved, let element = shape(from: g.start, to: end, event: event) {
                let id = add(element)
                selection = Selection(elements: [id])
                commit("Add Shape", from: g.before)
                liveShape = LiveShape(id: id, tool: tool, start: g.start, end: end,
                                      constrain: event.modifiers.constrains, contours: element.contours)
            }
        case .area:
            preview = Preview()
            if let search = areaSearch { fillAreas(search) }
            areaSearch = nil
        case .stroke(let samples):
            preview = Preview()
            g.live?.end()
            if tool == .eraser {
                erase(along: samples.map(\.point), from: g.before)
            } else {
                finishFreehand(samples, stylus: g.stylus, from: g.before)
            }
        case .width(let drag):
            endWidth(drag, g)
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
        case .textPath(let text):
            if !g.moved { placeText(text, onPathAt: g.current) }
        }

        var change = ChangeSet()
        change.dirty = stale
        change.selectionChanged = true
        notify(change)
    }

    private func tapped(_ event: PointerEvent) {
        switch tool {
        case .addAnchor: tapAddAnchor(event)
        case .mirror, .repeating: tapReplica(event)
        case .warp: tapEffect(event)
        case .shapeBuilder: tapBuilder(event)
        case .width: select(pickElement(at: event.location).map { [$0.element] } ?? [])
        case .scissors: tapScissors(event)
        case .eyedropper: tapEyedropper(event)
        case .text:
            guard let pick = pickElement(at: event.location) else { return }
            select([pick.leaf])
            onRequest?(.editText(pick.leaf))
        default: break
        }
    }

    /// Moves the session to another object.
    private func tapReplica(_ event: PointerEvent) {
        guard let pick = pickElement(at: event.location), replicaSession?.sources.contains(pick.element) != true,
              replicaSession?.existing != pick.element else { return }
        finishReplicaSession()
        select([pick.element])
        beginReplicaSession()
    }

    // MARK: Shapes

    func styled(_ path: PathData, fill: Bool, keepArrows: Bool = false) -> Element {
        var stroke = defaults.activeStroke
        if !keepArrows { stroke = stroke?.withoutArrows }
        var style = Style(fill: fill ? defaults.fill : nil, stroke: stroke)
        if let gradient = style.fill?.gradient, let bounds = path.bounds {
            style.fillTransform = .default(for: bounds, centered: gradient.kind == .radial)
        } else if style.fill?.pattern != nil, let origin = path.bounds?.origin {
            style.fillTransform = FillTransform(start: .zero, end: .zero, transform: .translation(origin))
        }
        return Element(content: .path(path, style), opacity: defaults.opacity, blendMode: defaults.blendMode,
                       shadow: defaults.activeShadow)
    }

    private func shape(from start: Vec2, to end: Vec2, event: PointerEvent) -> Element? {
        let constrain = event.modifiers.constrains
        guard start.distance(to: end) > 0.5 / viewScale else { return nil }
        // A constrained drag keeps the inner radius while the outer one changes.
        if tool == .star {
            let outer = start.distance(to: end)
            if constrain, let previous = gesture?.starRadius {
                options.starInnerRatio = min(2, max(0.05, options.starInnerRatio * previous / outer))
            }
            gesture?.starRadius = outer
        }
        guard let path = outline(of: tool, from: start, to: end, constrain: constrain) else { return nil }
        return styled(path, fill: tool != .line, keepArrows: tool == .line)
    }

    private func outline(of tool: ToolKind, from start: Vec2, to end: Vec2, constrain: Bool) -> PathData? {
        switch tool {
        case .rectangle, .oval:
            let rect = PathData.dragRect(from: start, to: end, square: constrain)
            guard !rect.isEmpty else { return nil }
            return tool == .oval ? .oval(in: rect) : .roundedRectangle(rect, cornerRadius: options.cornerRadius)
        case .line:
            return .line(from: start, to: constrain ? start + (end - start).constrainedTo45Degrees : end)
        case .polygon:
            return .polygon(center: start, vertex: end, sides: options.polygonSides)
        case .star:
            return .star(center: start, tip: end, points: options.starPoints, innerRatio: options.starInnerRatio)
        case .spiral:
            return .spiral(center: start, end: end, decay: options.spiralDecay)
        default:
            return nil
        }
    }

    /// Redraws the shape just made with changed tool settings.
    func reshapeLiveShape() {
        guard gesture == nil, var live = liveShape, live.tool == tool, selection.elements == [live.id],
              drawing.find(live.id)?.contours == live.contours,
              let path = outline(of: live.tool, from: live.start, to: live.end, constrain: live.constrain),
              [path] != live.contours else { return }
        edit("Adjust Shape") {
            drawing.modify(live.id) { $0.setContours([path]) }
            selection.nodes = []
        }
        live.contours = [path]
        liveShape = live
    }

    // MARK: Freehand

    private func finishFreehand(_ samples: [StrokeSample], stylus: Bool, from before: Snapshot) {
        var points = samples.map(\.point)
        let closing = tool == .closedFreehand
        let error = options.smoothing / viewScale
        guard points.count > 1, let bounds = Rect.bounding(points),
              max(bounds.width, bounds.height) * viewScale >= Self.tapSlop else { return }
        if closing, points[0].distance(to: points[points.count - 1]) > error * 2 {
            points.append(points[0])
        }
        guard var path = CurveFit.smoothPath(for: points, error: error, attemptToClose: true) else { return }
        if closing { path = path.closing() }
        let id = add(freehand(path, samples, stylus: stylus, fill: closing || path.closed))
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
        let id = add(Element(content: .text(box, style), opacity: defaults.opacity,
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

extension Preview {
    /// What every replacement is the original transformed by, while that is so.
    var rigidTransform: Transform? { transform ?? offset.map { .translation($0) } }
}

extension Element {
    /// How far shadows, one inside another, can fall from what casts them.
    fileprivate var shadowReach: Double {
        let own = shadow.map { shadow in
            let around = shadow.expanding(.zero)
            return max(-around.minX, around.maxX, -around.minY, around.maxY)
        } ?? 0
        return own + (children?.map(\.shadowReach).max() ?? 0)
    }

    /// Writes contours back into a path, compound path or text on a path.
    mutating func setContours(_ contours: [PathData]) {
        switch content {
        case .path(_, let style):
            if let first = contours.first { content = .path(first, style) }
        case .textOnPath(_, let run, let style):
            if let first = contours.first { content = .textOnPath(first, run, style) }
        case .compoundPath(_, let style):
            content = .compoundPath(contours, style)
        case .text, .image, .group, .replica:
            break
        }
    }
}
