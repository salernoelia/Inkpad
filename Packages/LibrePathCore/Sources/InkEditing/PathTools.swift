import Foundation
import InkGeometry
import InkModel

/// Pen, anchor, scissors and eraser behaviour.
extension Editor {
    // MARK: Pen

    /// The path the pen is extending, if it is still open.
    var penPath: PathData? {
        guard let penTarget, let element = drawing.find(penTarget), case .path(let path, _) = element.content,
              !path.closed else { return nil }
        return path
    }

    func beganPen(_ event: PointerEvent, _ g: inout Gesture) {
        let point = snap(event.location, excluding: [])
        let reach = Self.nodeTolerance / 2 / viewScale

        // What is already there can be adjusted without leaving the pen.
        if let adjustment = penAdjustment(at: event) {
            g.kind = adjustment
            return
        }

        if penPath == nil {
            // Continue an end of a selected open path.
            for element in selectedElements {
                guard case .path(let path, _) = element.content, !path.closed, let first = path.nodes.first,
                      let last = path.nodes.last else { continue }
                if last.anchor.distance(to: event.location) <= reach {
                    penTarget = element.id
                } else if first.anchor.distance(to: event.location) <= reach {
                    drawing.modify(element.id) { $0.reverseContours() }
                    penTarget = element.id
                } else {
                    continue
                }
                g.kind = .pen(node: path.nodes.count - 1)
                selection = Selection(elements: [element.id], nodes: [NodeRef(element: element.id, node: path.nodes.count - 1)])
                return
            }
            penTarget = nil
        }

        if var path = penPath, let id = penTarget {
            if path.nodes.count > 1, path.nodes[0].anchor.distance(to: event.location) <= reach {
                path.closed = true
                drawing.modify(id) { element in
                    element.path = path
                    if var style = element.style, style.fill == nil {
                        style.fill = self.defaults.fill
                        element.style = style
                    }
                }
                g.kind = .pen(node: 0)
                selection = Selection(elements: [id], nodes: [NodeRef(element: id, node: 0)])
                return
            }
            if path.nodes[path.nodes.count - 1].anchor.distance(to: event.location) <= reach {
                if event.tapCount >= 2 {
                    finishPenPath()
                } else {
                    g.kind = .pen(node: path.nodes.count - 1)
                }
                return
            }
            path.nodes.append(BezierNode(point))
            drawing.modify(id) { $0.path = path }
            g.kind = .pen(node: path.nodes.count - 1)
            selection = Selection(elements: [id], nodes: [NodeRef(element: id, node: path.nodes.count - 1)])
            return
        }

        let id = add(styled(PathData(nodes: [BezierNode(point)]), fill: true))
        penTarget = id
        selection = Selection(elements: [id], nodes: [NodeRef(element: id, node: 0)])
        g.kind = .pen(node: 0)
    }

    /// A drag on a handle or an anchor that is already placed. The two ends
    /// of an open path are left to the pen, which closes and continues there.
    private func penAdjustment(at event: PointerEvent) -> Gesture.Kind? {
        guard let control = pickControl(at: event.location) else { return nil }
        switch control.part {
        case .handle(let ref, let handle):
            let reflection = drawing.find(ref.element)?.contours[ref.contour].nodes[ref.node].reflectionMode ?? .independent
            return .handle(ref, handle, reflection)
        case .node(let ref):
            if case .path(let path, _)? = drawing.find(ref.element)?.content, !path.closed,
               ref.node == 0 || ref.node == path.nodes.count - 1 {
                return nil
            }
            let wasSelected = selection.nodes.contains(ref)
            if !wasSelected { selection.nodes = [ref] }
            return .nodes(ref, wasSelected: wasSelected)
        default:
            return nil
        }
    }

    func penPreview(index: Int, to point: Vec2, independent: Bool) -> Preview {
        var preview = Preview()
        guard let id = penTarget, let topID = drawing.topLevelID(of: id), var top = drawing.element(topID) else {
            return preview
        }
        top.modify(id) { element in
            var contours = element.contours
            guard var path = contours.first, path.nodes.indices.contains(index) else { return }
            var node = path.nodes[index]
            node.outPoint = point
            if !independent { node.inPoint = node.anchor * 2 - point }
            path.nodes[index] = node
            contours[0] = path
            element.setContours(contours)
        }
        preview.replacements[topID] = top
        return preview
    }

    func endPen(before: Snapshot) {
        applyPreview()
        commit("Pen", from: before)
        if let id = penTarget, drawing.find(id)?.path?.closed == true { penTarget = nil }
    }

    /// Ends the current pen path. A lone anchor is not worth keeping.
    public func finishPenPath() {
        endTextEditing()
        finishReplicaSession()
        finishEffectSession()
        finishSimplifySession()
        finishTraceSession()
        finishShapeBuilder()
        guard let id = penTarget else { return }
        penTarget = nil
        if let path = drawing.find(id)?.path, path.nodes.count < 2 {
            let before = snapshot
            drawing.removeAnywhere([id])
            selection.clear()
            var change = changes(from: before)
            change.selectionChanged = true
            notify(change)
        }
    }

    public var isDrawingWithPen: Bool { penTarget != nil }

    // MARK: Anchors

    func tapAddAnchor(_ event: PointerEvent) {
        let before = snapshot
        if let control = pickControl(at: event.location), case .node(let ref) = control.part,
           let element = drawing.find(ref.element) {
            var contours = element.contours
            guard contours[ref.contour].nodes.count > 2 else { return }
            contours[ref.contour] = contours[ref.contour].removingNodes([ref.node])
            drawing.modify(ref.element) { $0.setContours(contours) }
            selection.nodes = []
            commit("Delete Anchor", from: before)
            return
        }
        guard let pick = pickElement(at: event.location), let element = drawing.find(pick.leaf) else {
            select([])
            return
        }
        if selection.contains(pick.leaf), case .edge(let c, let segment, let t) = pick.part {
            var contours = element.contours
            let inserted = contours[c].insertingNode(segment: segment, at: t)
            contours[c] = inserted.path
            drawing.modify(pick.leaf) { $0.setContours(contours) }
            selection.nodes = [NodeRef(element: pick.leaf, contour: c, node: inserted.nodeIndex)]
            commit("Add Anchor", from: before)
        } else {
            select([pick.leaf])
        }
    }

    // MARK: Scissors

    func tapScissors(_ event: PointerEvent) {
        let reach = Self.nodeTolerance / 2 / viewScale
        guard let pick = pickElement(at: event.location), let element = drawing.find(pick.leaf),
              case .edge(let c, let segment, let t) = pick.part else { return }
        var contours = element.contours
        let contour = contours[c]
        let pieces: [PathData]
        if let node = contour.nodes.indices.first(where: { contour.nodes[$0].anchor.distance(to: event.location) <= reach }) {
            pieces = contour.splitting(atNode: node)
        } else {
            pieces = contour.splitting(segment: segment, at: t)
        }
        guard pieces != [contour] else { return }
        let before = snapshot
        guard cut(pick.leaf, contour: c, into: pieces) else { return }
        commit("Cut Path", from: before)
    }

    /// Replaces contour `c` of the element `id` with the parts it was cut into.
    func cut(_ id: ElementID, contour c: Int, into pieces: [PathData]) -> Bool {
        guard let element = drawing.find(id) else { return false }
        switch element.content {
        case .path:
            guard let results = divide(element, into: pieces) else { return false }
            selection = Selection(elements: Set(results))
        case .compoundPath:
            var contours = element.contours
            contours.replaceSubrange(c...c, with: pieces)
            drawing.modify(id) { $0.setContours(contours) }
            selection = Selection(elements: [id])
        default:
            return false
        }
        return true
    }

    /// Puts the parts of a path in its place, each with the widths it had there.
    private func divide(_ element: Element, into pieces: [PathData]) -> [ElementID]? {
        guard case .path(let whole, let style) = element.content, !pieces.isEmpty,
              let position = drawing.locate(element.id)?.position else { return nil }
        let widths = Self.widths(of: pieces, from: whole, style.stroke?.profile)
        var first = element
        first.content = .path(pieces[0], style)
        first.style?.stroke?.profile = widths[0]
        var results = [element.id]
        // The rest go straight after the first, last one first.
        for (piece, profile) in zip(pieces, widths).dropFirst().reversed() {
            var rest = first
            var restStyle = style.appearance
            restStyle.masked = nil
            restStyle.stroke?.profile = profile
            rest.content = .path(piece, restStyle)
            rest = drawing.assigningNewIDs(to: rest)
            if drawing[position].id == element.id {
                drawing.layers[position.layer].elements.insert(rest, at: position.index + 1)
            } else {
                drawing.insert(rest, after: element.id)
            }
            results.append(rest.id)
        }
        drawing.modify(element.id) { $0 = first }
        return results
    }

    /// The share of a path's changing width that belongs to each of its parts.
    private static func widths(of pieces: [PathData], from whole: PathData, _ profile: WidthProfile?) -> [WidthProfile?] {
        guard let profile, whole.length > 0 else { return pieces.map { _ in nil } }
        let measure = PathMeasure(whole)
        return pieces.map { piece in
            guard let start = piece.nodes.first?.anchor, let location = whole.nearest(to: start) else { return profile }
            let from = measure.share(segment: location.segment, t: location.t)
            let to = from + piece.length / measure.length
            if to <= 1 + 1e-6 { return profile.part(from: from, to: min(1, to)) }
            // A closed path opened somewhere else runs over its old start.
            let before = profile.part(from: from, to: 1)
            return before.followed(by: profile.part(from: 0, to: to - 1), share: (1 - from) / (to - from))
        }
    }

    // MARK: Eraser

    func erase(along points: [Vec2], from before: Snapshot) {
        let width = options.eraserSize / viewScale
        let stroke = LineStyle(width: width, cap: .round, join: .round)
        var spine = CurveFit.smoothPath(for: points, error: 1 / viewScale, attemptToClose: false)
        if spine == nil, let p = points.first {
            // A tap stamps a single dot.
            spine = .line(from: p, to: p + Vec2(0.01, 0))
        }
        guard let spine else { return }
        let area = booleanEngine.outlineStroke([spine], stroke)
        guard let areaBounds = Rect.union(area.map(\.bounds)) else { return }

        let targets = selection.isEmpty ? editableLayers.flatMap(\.elements) : selectedElements
        var results: Set<ElementID> = []
        for target in targets {
            // What is rubbed out of a distorted shape is what shows of it.
            let element = flat(target)
            guard let bounds = geometry.bounds(of: element), bounds.intersects(areaBounds),
                  let style = element.style else { continue }
            let contours: [PathData]
            switch element.content {
            case .path(let p, _): contours = [p]
            case .compoundPath(let p, _): contours = p
            default: continue
            }

            let isArea = element.path.map(\.closed) ?? (style.fill != nil)
            var pieces: [PathData]
            if isArea {
                pieces = booleanEngine.combine([(contours, style.fillRule), (area, .evenOdd)], .subtract)
            } else {
                pieces = contours.flatMap { $0.clipped(outside: area) }
            }
            if pieces == contours { continue }
            let selected = selection.contains(element.id)
            let ids: [ElementID]
            if !isArea, element.effects == nil, style.stroke?.profile != nil, let parts = divide(element, into: pieces) {
                ids = parts
            } else {
                ids = replace(element, with: pieces, filled: isArea)
            }
            if selected { results.formUnion(ids) }
        }
        if !selection.isEmpty { selection = Selection(elements: results) }
        commit("Erase", from: before)
    }

    /// Swaps an element for what is left of it, keeping its appearance.
    private func replace(_ element: Element, with pieces: [PathData], filled: Bool) -> [ElementID] {
        guard !pieces.isEmpty, var style = element.style else {
            drawing.removeAnywhere([element.id])
            return []
        }
        var result = element
        if pieces.count == 1 {
            result.content = .path(pieces[0], style)
        } else {
            if filled { style.fillRule = .evenOdd }
            result.content = .compoundPath(pieces, style)
        }
        drawing.modify(element.id) { $0 = result }
        return [element.id]
    }
}

extension Drawing {
    /// Inserts next to an element nested in a group.
    mutating func insert(_ new: Element, after id: ElementID) {
        func visit(_ element: inout Element) -> Bool {
            guard var children = element.children else { return false }
            if let i = children.firstIndex(where: { $0.id == id }) {
                children.insert(new, at: i + 1)
                element.content = .group(children)
                return true
            }
            for i in children.indices where visit(&children[i]) {
                element.content = .group(children)
                return true
            }
            return false
        }
        for l in layers.indices {
            if let i = layers[l].elements.firstIndex(where: { $0.id == id }) {
                layers[l].elements.insert(new, at: i + 1)
                return
            }
            for i in layers[l].elements.indices where visit(&layers[l].elements[i]) { return }
        }
    }
}

extension PathData {
    /// The parts of an open path lying outside the given area.
    func clipped(outside area: [PathData]) -> [PathData] {
        var pieces: [[BezierSegment]] = [[]]
        var changed = false
        for segment in segments {
            var cuts: [(t: Double, point: Vec2)] = []
            for contour in area {
                for edge in contour.segments where edge.controlBounds.intersects(segment.controlBounds) {
                    for point in segment.intersections(with: edge) {
                        cuts.append((segment.nearest(to: point).t, point))
                    }
                }
            }
            var parts: [BezierSegment] = []
            var rest = segment
            var previous = segment.p0
            for cut in cuts.sorted(by: { $0.t < $1.t }) where cut.t > 1e-4 && cut.t < 1 - 1e-4 {
                guard cut.point.distance(to: previous) > 0.05 else { continue }
                // Straight segments are not parametrised by length, so the cut
                // has to be located again on what is left of the segment.
                let split = rest.split(at: rest.nearest(to: cut.point).t)
                parts.append(split.0)
                rest = split.1
                previous = cut.point
            }
            parts.append(rest)

            for part in parts {
                if PathData.contains(part.point(at: 0.5), paths: area, fillRule: .evenOdd) {
                    changed = true
                    if !pieces[pieces.count - 1].isEmpty { pieces.append([]) }
                } else {
                    pieces[pieces.count - 1].append(part)
                }
            }
        }
        guard changed else { return [self] }
        return pieces.filter { !$0.isEmpty }.map { PathData(segments: $0, closed: false) }
    }
}
