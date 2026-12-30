import InkGeometry
import InkModel

public enum PickPart: Hashable, Sendable {
    case node(NodeRef)
    case handle(NodeRef, BezierNode.Handle)
    case edge(contour: Int, segment: Int, t: Double)
    case fill
    case gradientStart, gradientEnd
    case tile(TileHandle)
    case textWidth(left: Bool)
    /// The knob that slides text along its path.
    case textStart
    /// A corner of the frame around a picture, for resizing it.
    case frameCorner(Int)
    case frameSide(Int)
    /// The knob that turns a picture.
    case frameRotate
}

public struct Pick: Hashable, Sendable {
    /// The top-level element, or the part of the focused group.
    public var element: ElementID
    /// The innermost element under the point; equals `element` outside groups.
    public var leaf: ElementID
    public var part: PickPart
}

/// The box around the selection, clockwise from top left.
struct TransformFrame {
    var element: ElementID
    /// The corners of what is framed.
    var outline: [Vec2]
    /// The box drawn.
    var corners: [Vec2]
    var sides: [(Int, Vec2)]
    var edge: Vec2
    var knob: Vec2
}

extension Rect {
    /// How far `point` is from the box, nothing inside it.
    fileprivate func distance(to point: Vec2) -> Double {
        let dx = max(minX - point.x, 0, point.x - maxX)
        let dy = max(minY - point.y, 0, point.y - maxY)
        return (dx * dx + dy * dy).squareRoot()
    }
}

extension Editor {
    /// Reach of a finger or pointer, in screen points.
    public static let tolerance = 12.0
    public static let nodeTolerance = 25.0

    /// How far the turning knob stands off the frame, in screen points.
    static let knobDistance = 32.0
    /// How far the box stands off objects with anchors, so both can be grabbed.
    static let framePadding = 16.0

    /// Points around the selection and the grips on it, which controls beside it keep clear of.
    public var selectionOutline: [Vec2] {
        let grips = effectControls.map(\.point)
        if let frame = transformFrame() { return frame.corners + [frame.knob] + grips }
        return (bounds(of: elements(of: displayedSelection))?.corners ?? []) + grips
    }

    /// The box around whole selected objects, for resizing and turning them.
    /// It gives way while points are picked out.
    func transformFrame() -> TransformFrame? {
        let selection = displayedSelection
        guard tool.selectsObjects || tool == .scale || tool == .rotate,
              selection.nodes.isEmpty, tileEdit == nil, textSession == nil else { return nil }
        // Out of the way of a selection being dragged out.
        if let gesture, gesture.moved {
            switch gesture.kind {
            case .marquee, .sweep: return nil
            default: break
            }
        }
        let selected = elements(of: selection)
        guard let first = selected.first, selected.allSatisfy({ element in
            drawing.layers.contains { $0.isEditable && $0.elements.contains { $0.find(element.id) != nil } }
        }) else { return nil }

        // A lone picture or text box keeps its own tilt.
        var outline: [Vec2]
        var isText = false
        switch first.content {
        case .text, .image:
            if case .text = first.content { isText = selected.count == 1 }
            guard selected.count == 1 else { fallthrough }
            guard let corners = geometry.frameCorners(of: first) else { return nil }
            outline = corners
        default:
            guard let bounds = bounds(of: selected) else { return nil }
            outline = bounds.corners
        }
        guard outline.count == 4 else { return nil }
        // While dragging, the frame follows the preview.
        if let transform = preview.transform { outline = outline.map(transform.apply) }
        if let offset = preview.offset { outline = outline.map { $0 + offset } }

        let width = outline[1] - outline[0]
        let height = outline[3] - outline[0]
        let u = width.lengthSquared > 0 ? width.normalized : Vec2(1, 0)
        let v = height.lengthSquared > 0 ? height.normalized : Vec2(0, 1)
        let hasAnchors = showsAnchors(selected) && selected.flatMap(leaves).contains { !$0.contours.isEmpty }
        let pad = hasAnchors ? Self.framePadding / viewScale : 0
        let corners = [outline[0] - (u + v) * pad, outline[1] + (u - v) * pad,
                       outline[2] + (u + v) * pad, outline[3] - (u - v) * pad]

        // Sides stretch one way. Small boxes have no room for them, and a text
        // box has its width handles there.
        let sides: [(Int, Vec2)] = isText ? [] : (0..<4).compactMap { i in
            let along = corners[(i + 1) % 4] - corners[i]
            let across = i.isMultiple(of: 2) ? height : width
            guard along.length * viewScale >= 64, across.lengthSquared > 0 else { return nil }
            return (i, Vec2.midpoint(corners[i], corners[(i + 1) % 4]))
        }
        let edge = Vec2.midpoint(corners[2], corners[3])
        return TransformFrame(element: first.id, outline: outline, corners: corners, sides: sides,
                              edge: edge, knob: edge + v * (Self.knobDistance / viewScale))
    }

    /// Anchors, handles and widgets of the current selection.
    func pickControl(at point: Vec2) -> Pick? {
        if let grip = brushGrip(), grip.point.distance(to: point) <= Self.nodeTolerance / 2 / viewScale {
            return Pick(element: drawing.topLevelID(of: grip.element) ?? grip.element, leaf: grip.element, part: .tile(.brush))
        }
        if let key = keyTile, let element = drawing.find(key.element),
           let handle = pickTileHandle(at: point, of: element) {
            return Pick(element: drawing.topLevelID(of: element.id) ?? element.id, leaf: element.id, part: .tile(handle))
        }
        guard !selection.isEmpty else { return nil }
        let reach = Self.nodeTolerance / 2 / viewScale
        var best: (Pick, Double)?
        func offer(_ element: ElementID, _ part: PickPart, at location: Vec2, bias: Double = 0) {
            let distance = location.distance(to: point) + bias
            if location.distance(to: point) <= reach, distance < (best?.1 ?? .infinity) {
                best = (Pick(element: drawing.topLevelID(of: element) ?? element, leaf: element, part: part), distance)
            }
        }

        if let frame = transformFrame() {
            for (i, corner) in frame.corners.enumerated() {
                offer(frame.element, .frameCorner(i), at: corner)
            }
            for (i, point) in frame.sides {
                offer(frame.element, .frameSide(i), at: point)
            }
            offer(frame.element, .frameRotate, at: frame.knob)
        }

        let selected = selectedElements
        let grabsAnchors = showsAnchors(selected)
        for element in selected.reversed() {
            let bent = isBent(element)
            if !bent, selection.count == 1, let style = element.style, style.fill?.gradient != nil,
               let ft = style.fillTransform, tool.isSelection {
                offer(element.id, .gradientStart, at: ft.transformedStart)
                offer(element.id, .gradientEnd, at: ft.transformedEnd)
            }
            switch element.content {
            case _ where bent:
                break
            case .text:
                for (i, p) in textHandles(element).enumerated() {
                    offer(element.id, .textWidth(left: i == 0), at: p)
                }
            case .textOnPath(let path, let run, _):
                if selection.count == 1, let p = textStartPoint(path, run) {
                    offer(element.id, .textStart, at: p)
                }
            default:
                break
            }
            guard grabsAnchors else { continue }
            for (leaf, placement) in placedLeaves(of: element.id).reversed() {
                for (c, contour) in leaf.contours.enumerated() {
                    for (n, source) in contour.nodes.enumerated() {
                        guard let node = placement.place(source) else { continue }
                        let ref = NodeRef(element: leaf.id, contour: c, node: n)
                        offer(leaf.id, .node(ref), at: node.anchor)
                        // Handles only show, and can only be grabbed, on selected nodes.
                        if selection.nodes.contains(ref) {
                            if node.hasInPoint { offer(leaf.id, .handle(ref, .in), at: node.inPoint, bias: -reach / 2) }
                            if node.hasOutPoint { offer(leaf.id, .handle(ref, .out), at: node.outPoint, bias: -reach / 2) }
                        }
                    }
                }
            }
        }
        return best?.0
    }

    /// Midpoints of the left and right sides of a text box.
    func textHandles(_ element: Element) -> [Vec2] {
        guard case .text = element.content, let c = geometry.frameCorners(of: element) else { return [] }
        let left = Vec2.midpoint(c[0], c[3])
        let right = Vec2.midpoint(c[1], c[2])
        // Just outside the box, so that the handles never cover the text.
        let outward = (right - left).normalized * (10 / viewScale)
        return [left - outward, right + outward]
    }

    func textStartPoint(_ path: PathData, _ run: TextRun) -> Vec2? {
        var remaining = run.startOffset
        for segment in path.segments {
            let length = segment.length
            if remaining <= length { return segment.point(at: segment.parameter(atDistance: remaining)) }
            remaining -= length
        }
        return path.nodes.last?.anchor
    }

    /// Selects what is under a right click, unless it is selected already. Beside everything it
    /// selects nothing.
    public func selectForMenu(at point: Vec2) {
        // Picked points have a menu of their own.
        guard selection.nodes.isEmpty else { return }
        let picked = pickElement(at: point)?.element
        if let picked, selection.elements.contains(picked) { return }
        select(picked.map { [$0] } ?? [])
    }

    /// The front-most element under the point.
    func pickElement(at point: Vec2, excluding: Set<ElementID> = [], tolerance override: Double? = nil) -> Pick? {
        let reach = (override ?? Self.tolerance) / viewScale
        let geometry = self.geometry
        let layers = editableLayers
        for layer in layers.reversed() {
            for element in layer.elements.reversed() where !excluding.contains(element.id) {
                guard let bounds = boundsCache.bounds(of: element, geometry: geometry).painted,
                      bounds.expanded(by: reach).contains(point) else { continue }
                if let hit = hit(element, at: point, reach: reach, geometry: geometry) {
                    return Pick(element: element.id, leaf: hit.leaf, part: hit.part)
                }
            }
        }
        // Inside a mirror or repeat its copies stand for what they are of.
        if !isUnfolded, let group = focus.flatMap({ drawing.find($0) }), group.replicator != nil,
           let hit = hit(group, at: point, reach: reach, geometry: geometry),
           let part = layers.flatMap(\.elements).first(where: { $0.find(hit.leaf) != nil }), !excluding.contains(part.id) {
            return Pick(element: part.id, leaf: hit.leaf, part: hit.part)
        }
        return nil
    }

    private func hit(_ element: Element, at point: Vec2, reach: Double,
                     geometry: ElementGeometry) -> (leaf: ElementID, part: PickPart)? {
        if element.effects != nil {
            guard let found = hit(geometry.resolved(element), at: point, reach: reach, geometry: geometry) else { return nil }
            // Segments of the distorted outline are not those of the path.
            return (found.leaf, element.id == sourceEdit ? found.part : .fill)
        }
        func frameHit() -> Bool {
            guard let corners = geometry.frameCorners(of: element) else { return false }
            let frame = PathData(points: corners, closed: true)
            return frame.contains(point) || (frame.nearest(to: point)?.distance ?? .infinity) <= reach
        }

        switch element.content {
        case .group(let children):
            for child in children.reversed() {
                if let result = hit(child, at: point, reach: reach, geometry: geometry) { return result }
            }
            return nil
        case .replica(let replicator, let children):
            // Any copy can be grabbed: the point is mapped back to the source.
            for transform in replicator.transforms {
                guard let inverse = transform.inverted() else { continue }
                let local = inverse.apply(point)
                for child in children.reversed() {
                    if let result = hit(child, at: local, reach: reach, geometry: geometry) { return result }
                }
            }
            return nil
        case .text:
            return frameHit() ? (element.id, .fill) : nil
        case .image:
            return frameHit() ? (element.id, .fill) : nil
        case .textOnPath(let path, let run, _):
            let layout = textEngine.layout(run, along: path)
            if layout.glyphs.contains(where: { glyph in
                Rect.union(glyph.map(\.bounds))?.expanded(by: reach / 2).contains(point) == true
            }) {
                return (element.id, .fill)
            }
            fallthrough
        case .path, .compoundPath:
            guard let style = element.style else { return nil }
            let contours = element.contours
            let edgeReach = reach + (style.visibleStroke?.reach ?? 0)
            var closest: (distance: Double, part: PickPart)?
            for (c, contour) in contours.enumerated() {
                // The outline is no nearer than its box.
                guard let box = contour.bounds,
                      box.distance(to: point) <= min(edgeReach, closest?.distance ?? .infinity) + 1e-6 else { continue }
                if let location = contour.nearest(to: point), location.distance <= edgeReach,
                   location.distance < (closest?.distance ?? .infinity) {
                    closest = (location.distance, .edge(contour: c, segment: location.segment, t: location.t))
                }
            }
            if let closest { return (element.id, closest.part) }
            let filled = style.fill != nil || style.masked != nil
            if filled, PathData.contains(point, paths: contours, fillRule: style.fillRule) {
                return (element.id, .fill)
            }
            return nil
        }
    }

    /// Elements touched by a selection rectangle.
    func elements(in rect: Rect) -> Set<ElementID> {
        hits(near: rect, frame: { $0.intersects(rect) || $0.contains(rect.center) }) { element in
            let contours = element.contours
            if contours.contains(where: { $0.intersects(rect) }) { return true }
            // A marquee drawn inside a filled shape selects it too.
            return element.style?.fill != nil
                && PathData.contains(rect.center, paths: contours, fillRule: element.style?.fillRule ?? .nonZero)
                && rect.width * rect.height == 0
        }
    }

    /// Elements a lasso or selection line takes.
    func elements(in sweep: Sweep) -> Set<ElementID> {
        hits(near: sweep.bounds, frame: sweep.covers) { $0.contours.contains(where: sweep.touches) }
    }

    private func hits(near area: Rect, frame: (PathData) -> Bool, outline: (Element) -> Bool) -> Set<ElementID> {
        var result: Set<ElementID> = []
        let geometry = self.geometry
        func touches(_ element: Element) -> Bool {
            if element.effects != nil { return touches(geometry.resolved(element)) }
            switch element.content {
            case .group(let children):
                return children.contains(where: touches)
            case .replica:
                return element.copies.contains(where: touches)
            case .text, .image:
                guard let c = geometry.frameCorners(of: element) else { return false }
                return frame(PathData(points: c, closed: true))
            case .path, .compoundPath, .textOnPath:
                return outline(element)
            }
        }
        for layer in editableLayers {
            for element in layer.elements {
                guard let bounds = boundsCache.bounds(of: element, geometry: geometry).painted,
                      bounds.intersects(area) else { continue }
                if touches(element) { result.insert(element.id) }
            }
        }
        return result
    }

    /// Anchors inside a selection shape, for elements already selected.
    func nodes(of ids: Set<ElementID>, where inside: (Vec2) -> Bool) -> Set<NodeRef> {
        var result: Set<NodeRef> = []
        for id in ids {
            guard let element = drawing.find(id) else { continue }
            let placement = self.placement(of: id)
            for (c, contour) in element.contours.enumerated() {
                for (n, node) in contour.nodes.enumerated() where placement.place(node).map({ inside($0.anchor) }) ?? false {
                    result.insert(NodeRef(element: id, contour: c, node: n))
                }
            }
        }
        return result
    }
}
