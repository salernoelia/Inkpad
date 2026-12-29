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
    /// The knob that turns a picture.
    case frameRotate
}

public struct Pick: Hashable, Sendable {
    /// The top-level element.
    public var element: ElementID
    /// The innermost element under the point; equals `element` outside groups.
    public var leaf: ElementID
    public var part: PickPart
}

extension Editor {
    /// Reach of a finger or pointer, in screen points.
    public static let tolerance = 12.0
    public static let nodeTolerance = 25.0

    /// How far the turning knob stands off the frame, in screen points.
    static let knobDistance = 32.0

    /// Handles for resizing and turning a picture, which has no anchors to
    /// drag. Only while it is the one thing selected.
    func transformFrame() -> (element: ElementID, corners: [Vec2], edge: Vec2, knob: Vec2)? {
        let selection = displayedSelection
        guard tool.isSelection, selection.count == 1, let id = selection.elements.first,
              let element = drawing.find(id), case .image = element.content,
              drawing.layers.contains(where: { $0.isEditable && $0.elements.contains { $0.find(id) != nil } }),
              var corners = geometry.frameCorners(of: element), corners.count == 4 else { return nil }
        // While dragging, the frame follows the preview.
        if let transform = preview.transform { corners = corners.map(transform.apply) }
        if let offset = preview.offset { corners = corners.map { $0 + offset } }
        let edge = (corners[0] + corners[1]) * 0.5
        let out = (edge - (corners[2] + corners[3]) * 0.5).normalized
        return (id, corners, edge, edge + out * (Self.knobDistance / viewScale))
    }

    /// Anchors, handles and widgets of the current selection.
    func pickControl(at point: Vec2) -> Pick? {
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
            offer(frame.element, .frameRotate, at: frame.knob)
        }

        let selected = selectedElements
        let grabsAnchors = showsAnchors(selected)
        for element in selected.reversed() {
            if selection.count == 1, let style = element.style, style.fill?.gradient != nil,
               let ft = style.fillTransform, tool.isSelection {
                offer(element.id, .gradientStart, at: ft.transformedStart)
                offer(element.id, .gradientEnd, at: ft.transformedEnd)
            }
            switch element.content {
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
            for leaf in leaves(element).reversed() {
                for (c, contour) in leaf.contours.enumerated() {
                    for (n, node) in contour.nodes.enumerated() {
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

    /// The front-most element under the point.
    func pickElement(at point: Vec2, excluding: Set<ElementID> = [], tolerance override: Double? = nil) -> Pick? {
        let reach = (override ?? Self.tolerance) / viewScale
        let geometry = self.geometry
        for layer in editableLayers.reversed() {
            for element in layer.elements.reversed() where !excluding.contains(element.id) {
                guard let bounds = boundsCache.bounds(of: element, geometry: geometry).painted,
                      bounds.expanded(by: reach).contains(point) else { continue }
                if let hit = hit(element, at: point, reach: reach, geometry: geometry) {
                    return Pick(element: element.id, leaf: hit.leaf, part: hit.part)
                }
            }
        }
        return nil
    }

    private func hit(_ element: Element, at point: Vec2, reach: Double,
                     geometry: ElementGeometry) -> (leaf: ElementID, part: PickPart)? {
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
            let edgeReach = reach + (style.visibleStroke?.width ?? 0) / 2
            var closest: (distance: Double, part: PickPart)?
            for (c, contour) in contours.enumerated() {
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
        var result: Set<ElementID> = []
        let geometry = self.geometry
        func touches(_ element: Element) -> Bool {
            switch element.content {
            case .group(let children):
                return children.contains(where: touches)
            case .replica:
                return element.copies.contains(where: touches)
            case .text, .image:
                guard let c = geometry.frameCorners(of: element) else { return false }
                let frame = PathData(points: c, closed: true)
                return frame.intersects(rect) || frame.contains(rect.center)
            case .path, .compoundPath, .textOnPath:
                let contours = element.contours
                if contours.contains(where: { $0.intersects(rect) }) { return true }
                // A marquee drawn inside a filled shape selects it too.
                return element.style?.fill != nil
                    && PathData.contains(rect.center, paths: contours, fillRule: element.style?.fillRule ?? .nonZero)
                    && rect.width * rect.height == 0
            }
        }
        for layer in editableLayers {
            for element in layer.elements {
                guard let bounds = boundsCache.bounds(of: element, geometry: geometry).painted,
                      bounds.intersects(rect) else { continue }
                if touches(element) { result.insert(element.id) }
            }
        }
        return result
    }

    /// Anchors inside a rectangle, for elements already selected.
    func nodes(in rect: Rect, of ids: Set<ElementID>) -> Set<NodeRef> {
        var result: Set<NodeRef> = []
        for id in ids {
            guard let element = drawing.find(id) else { continue }
            for (c, contour) in element.contours.enumerated() {
                for (n, node) in contour.nodes.enumerated() where rect.contains(node.anchor) {
                    result.insert(NodeRef(element: id, contour: c, node: n))
                }
            }
        }
        return result
    }
}
