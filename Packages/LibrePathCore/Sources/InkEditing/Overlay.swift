import InkGeometry
import InkModel

extension Editor {
    /// Most anchors drawn at once. Beyond this a selection only gets outlines,
    /// which keeps a select-all in a huge drawing responsive.
    public static let anchorLimit = 5000

    /// Editing chrome for the current selection and gesture, in paint order.
    public func overlay() -> [OverlayPrimitive] {
        var result: [OverlayPrimitive] = []
        let geometry = self.geometry

        // While typing only the box shows, so that no handle is in the way.
        if let id = editingText, let element = drawing.find(id) {
            var corners = geometry.bounds(of: element)?.corners
            if case .text(let box, _) = element.content {
                // An empty box still shows where the first line will go.
                let height = max(geometry.textEngine.layout(box).naturalSize.height, geometry.textEngine.linePitch(of: box))
                corners = Rect(x: 0, y: 0, width: box.width, height: height).corners.map(box.transform.apply)
            }
            if let corners { result.append(.quad(corners, drawing.activeLayer.highlightColor)) }
            return result
        }

        appendRulerGuides(to: &result)
        let selection = displayedSelection

        var colors: [ElementID: InkColor] = [:]
        if !selection.isEmpty {
            for layer in drawing.layers {
                for element in layer.elements {
                    for id in element.allIDs where selection.contains(id) { colors[id] = layer.highlightColor }
                }
            }
        }
        let activeColor = drawing.activeLayer.highlightColor

        // While dragging, chrome follows the preview.
        var shown = elements(of: selection)
        let resting = shown
        let rigid = rigidOutlines(of: resting, in: selection)
        if !preview.replacements.isEmpty {
            shown = shown.map { element in
                for top in preview.replacements.values {
                    if let updated = top.find(element.id) { return updated }
                }
                return element
            }
        }

        let showAnchors = showsAnchors(shown) && !tool.replicates && tool != .warp && tool != .width
            && tool != .shapeBuilder
        // The cage stands for the objects inside it.
        if effectSession != nil || simplifySession != nil || traceSession != nil || shapeBuilder != nil { shown = [] }
        for (element, original) in zip(shown, resting) {
            let color = colors[element.id] ?? activeColor
            appendOutline(rigid == nil ? painted(element) : original, moved: rigid, color: color,
                          geometry: geometry, to: &result)
            guard showAnchors else { continue }
            for (leaf, placement) in placedLeaves(of: element.id) {
                for (c, contour) in leaf.contours.enumerated() {
                    for (n, source) in contour.nodes.enumerated() {
                        guard let node = placement.place(source) else { continue }
                        let selected = selection.nodes.contains(NodeRef(element: leaf.id, contour: c, node: n))
                        if selected {
                            if node.hasInPoint { result.append(.controlHandle(node.inPoint, from: node.anchor, color)) }
                            if node.hasOutPoint { result.append(.controlHandle(node.outPoint, from: node.anchor, color)) }
                        }
                        result.append(.anchor(node.anchor, selected: selected, color))
                    }
                }
            }
            // Settings of the plain object have no place on a bent one.
            if isBent(element) { continue }
            switch element.content {
            case .text:
                for point in textHandles(element) { result.append(.textHandle(point, color)) }
            case .textOnPath(let path, let run, _):
                if shown.count == 1, let point = textStartPoint(path, run) { result.append(.textHandle(point, color)) }
            default:
                break
            }
            if shown.count == 1, tool.isSelection, let style = element.style, style.fill?.gradient != nil,
               let ft = style.fillTransform {
                result.append(.gradientAxis(ft.transformedStart, ft.transformedEnd))
                result.append(.gradientHandle(ft.transformedStart, color))
                result.append(.gradientHandle(ft.transformedEnd, color))
            }
        }

        appendReplica(to: &result)
        appendEffectCage(to: &result)
        appendSimplified(color: activeColor, to: &result)
        appendTraced(color: activeColor, to: &result)
        appendAreas(to: &result)
        appendWidths(shown, colors: colors, to: &result)
        appendKeyTile(color: activeColor, to: &result)

        if let frame = transformFrame() {
            result.append(.quad(frame.corners, InkColor(red: 0.176, green: 0.373, blue: 0.937)))
            result.append(.gradientAxis(frame.edge, frame.knob))
            for point in frame.corners + frame.sides.map(\.1) { result.append(.grip(point)) }
            result.append(.knob(frame.knob))
        }

        if gesture == nil, let id = hovered.element, !selection.contains(id), let element = drawing.find(id),
           let layer = drawing.layers.first(where: { $0.elements.contains { $0.find(id) != nil } }) {
            appendOutline(painted(element), color: layer.highlightColor, geometry: geometry, to: &result)
        }
        if let point = hovered.point, let color = hovered.color {
            result.append(.sample(point, color))
        }

        if tool == .scale || tool == .rotate, let pivot = transformPivot ?? selectionBounds?.center {
            result.append(.pivot(pivot))
        }

        if let gesture {
            switch gesture.kind {
            case .marquee where gesture.moved:
                result.append(.marquee(Rect(gesture.start, gesture.current)))
            case .sweep(let points, _, _) where gesture.moved:
                result.append(.lasso(points + [gesture.current], closed: tool == .lassoSelect))
            case .textBox where gesture.moved:
                result.append(.marquee(Rect(gesture.start, gesture.current)))
            case .stroke(let samples) where tool == .eraser:
                result.append(.brush(samples.map(\.point), width: options.eraserSize / viewScale))
            default:
                break
            }
        }
        for guide in guides { result.append(.guide(guide.0, guide.1)) }
        return result
    }

    /// How a drag moves all the selected objects alike, when their lines at rest
    /// can simply be moved along. Effects bend anew wherever they are.
    private func rigidOutlines(of resting: [Element], in selection: Selection) -> Transform? {
        guard let transform = preview.rigidTransform, selection.nodes.isEmpty, resting.count == selection.count,
              !preview.replacements.values.contains(where: \.hasEffectsInside) else { return nil }
        return transform
    }

    private func appendOutline(_ element: Element, moved: Transform? = nil, color: InkColor, geometry: ElementGeometry,
                               to result: inout [OverlayPrimitive]) {
        switch element.content {
        case .path, .compoundPath, .textOnPath:
            result.append(.outlines(element.contours, color, moved))
        case .text, .image:
            if let corners = geometry.frameCorners(of: element) {
                result.append(.quad(moved.map { corners.map($0.apply) } ?? corners, color))
            }
        case .group(let children), .replica(_, let children):
            for child in children { appendOutline(child, moved: moved, color: color, geometry: geometry, to: &result) }
        }
    }

    /// The outlines an image is being turned into, with their points.
    private func appendTraced(color: InkColor, to result: inout [OverlayPrimitive]) {
        guard !traceOutlines.isEmpty else { return }
        result.append(.outlines(traceOutlines, color, nil))
        result.append(.points(traceOutlines.flatMap { $0.nodes.map(\.anchor) }, color))
    }

    /// Mirror lines and grips of the session, or the faint lines of the guide.
    private func appendReplica(to result: inout [OverlayPrimitive]) {
        let session = replicaSession
        guard let replicator = session?.replicator ?? guide?.replicator else { return }
        let reach = (drawing.size.width + drawing.size.height)
        for axis in replicator.axes {
            // A rotation's lines are spokes; a mirror line runs both ways.
            let back = replicator.mirrorMode == .rotate ? 0 : reach
            result.append(.axis(axis.origin - axis.direction * back, axis.origin + axis.direction * reach))
        }
        guard session != nil else { return }
        for item in replicaHandles() {
            switch item.handle {
            case .origin, .center: result.append(.puck(item.point))
            default: result.append(.knob(item.point))
            }
        }
    }

    private func appendKeyTile(color: InkColor, to result: inout [OverlayPrimitive]) {
        guard !tool.replicates else { return }
        if let grip = brushGrip() { result.append(.puck(grip.point)) }
        guard let key = keyTile else { return }
        // One tint for the tile and its grips, apart from the layer's colour.
        result.append(.quad(key.corners, InkColor(red: 0.176, green: 0.373, blue: 0.937)))
        for item in tileHandles(key) {
            switch item.handle {
            case .rotate:
                let top = Vec2.midpoint(key.corners[0], key.corners[1])
                result.append(.gradientAxis(top, item.point))
                result.append(.knob(item.point))
            case .offset: result.append(.puck(item.point))
            default: result.append(.knob(item.point))
            }
        }
    }

    func publishOverlay() {
        var change = ChangeSet()
        change.selectionChanged = true
        notify(change)
    }
}

extension Element {
    fileprivate var hasEffectsInside: Bool {
        effects != nil || children?.contains(where: \.hasEffectsInside) == true
    }
}
