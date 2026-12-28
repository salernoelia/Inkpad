import InkGeometry
import InkModel

extension Editor {
    /// Editing chrome for the current selection and gesture, in paint order.
    public func overlay() -> [OverlayPrimitive] {
        var result: [OverlayPrimitive] = []
        let geometry = self.geometry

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
        var shown = selectedElements
        if !preview.replacements.isEmpty {
            shown = shown.map { element in
                for top in preview.replacements.values {
                    if let updated = top.find(element.id) { return updated }
                }
                return element
            }
        }

        // Large selections only get outlines; hundreds of anchors are noise.
        let showAnchors = shown.count <= 24
        for element in shown {
            let color = colors[element.id] ?? activeColor
            appendOutline(element, color: color, geometry: geometry, to: &result)
            guard showAnchors else { continue }
            for (c, contour) in element.contours.enumerated() {
                for (n, node) in contour.nodes.enumerated() {
                    let selected = selection.nodes.contains(NodeRef(element: element.id, contour: c, node: n))
                    if selected {
                        if node.hasInPoint { result.append(.controlHandle(node.inPoint, from: node.anchor, color)) }
                        if node.hasOutPoint { result.append(.controlHandle(node.outPoint, from: node.anchor, color)) }
                    }
                    result.append(.anchor(node.anchor, selected: selected, color))
                }
            }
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

        if gesture == nil, let id = hovered.element, !selection.contains(id), let element = drawing.find(id),
           let layer = drawing.layers.first(where: { $0.elements.contains { $0.find(id) != nil } }) {
            appendOutline(element, color: layer.highlightColor, geometry: geometry, to: &result)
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
            case .textBox where gesture.moved:
                result.append(.marquee(Rect(gesture.start, gesture.current)))
            case .stroke(let points) where tool == .eraser:
                result.append(.brush(points, width: options.eraserSize / viewScale))
            default:
                break
            }
        }
        for guide in guides { result.append(.guide(guide.0, guide.1)) }
        return result
    }

    private func appendOutline(_ element: Element, color: InkColor, geometry: ElementGeometry,
                               to result: inout [OverlayPrimitive]) {
        switch element.content {
        case .path, .compoundPath, .textOnPath:
            for contour in element.contours { result.append(.outline(contour, color)) }
        case .text, .image:
            if let corners = geometry.frameCorners(of: element) { result.append(.quad(corners, color)) }
        case .group(let children):
            for child in children { appendOutline(child, color: color, geometry: geometry, to: &result) }
        }
    }

    func publishOverlay() {
        var change = ChangeSet()
        change.selectionChanged = true
        notify(change)
    }
}
