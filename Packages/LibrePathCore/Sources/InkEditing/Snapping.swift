import Foundation
import InkGeometry
import InkModel

extension Editor {
    /// Applies the snapping the drawing has turned on to a dragged point.
    /// Anchors win over edges, edges over the grid.
    func snap(_ point: Vec2, excluding: Set<ElementID> = []) -> Vec2 {
        let settings = drawing.settings
        let reach = Self.tolerance / viewScale
        if settings.snapToPoints || settings.snapToEdges {
            var anchor: (Vec2, Double)?
            var edge: (Vec2, Double)?
            let geometry = self.geometry
            func visit(_ source: Element) {
                let element = geometry.resolved(source)
                element.children?.forEach(visit)
                for contour in element.contours {
                    if settings.snapToPoints {
                        for node in contour.nodes {
                            let d = node.anchor.distance(to: point)
                            if d <= reach, d < (anchor?.1 ?? .infinity) { anchor = (node.anchor, d) }
                        }
                    }
                    if settings.snapToEdges, let l = contour.nearest(to: point), l.distance <= reach,
                       l.distance < (edge?.1 ?? .infinity) {
                        edge = (l.point, l.distance)
                    }
                }
            }
            for layer in drawing.workingLayers where layer.visible {
                for element in layer.elements where !excluding.contains(element.id) {
                    guard let b = boundsCache.bounds(of: element, geometry: geometry).geometric,
                          b.expanded(by: reach).contains(point) else { continue }
                    visit(element)
                }
            }
            if let anchor { return anchor.0 }
            if let edge { return edge.0 }
        }
        return onGuides(point, else: settings.snapToGrid ? gridSnap(point) : point)
    }

    func gridSnap(_ point: Vec2) -> Vec2 {
        let s = drawing.settings.gridSpacing
        return Vec2((point.x / s).rounded() * s, (point.y / s).rounded() * s)
    }

    /// Adjusts a move so that the moved bounds line up with other objects or the
    /// page, recording guide lines to show.
    func guideAdjustment(moving bounds: Rect, by delta: Vec2, excluding: Set<ElementID>) -> Vec2 {
        let moved = bounds.offsetBy(delta)
        let reach = Self.tolerance / 2 / viewScale
        let geometry = self.geometry
        var targets = [canvasBounds]
        for layer in drawing.workingLayers where layer.visible {
            for element in layer.elements where !excluding.contains(element.id) {
                if let b = boundsCache.bounds(of: element, geometry: geometry).geometric { targets.append(b) }
            }
        }

        func best(_ values: (Rect) -> [Double]) -> (offset: Double, line: Double, target: Rect)? {
            var result: (Double, Double, Rect)?
            for target in targets {
                for line in values(target) {
                    for own in values(moved) {
                        let offset = line - own
                        if abs(offset) <= reach, abs(offset) < abs(result?.0 ?? .infinity) {
                            result = (offset, line, target)
                        }
                    }
                }
            }
            return result
        }

        var result = delta
        let x = best { [$0.minX, $0.midX, $0.maxX] }
        let y = best { [$0.minY, $0.midY, $0.maxY] }
        if let x { result.x += x.offset }
        if let y { result.y += y.offset }
        let final = bounds.offsetBy(result)
        if let x {
            guides.append((Vec2(x.line, min(final.minY, x.target.minY)), Vec2(x.line, max(final.maxY, x.target.maxY))))
        }
        if let y {
            guides.append((Vec2(min(final.minX, y.target.minX), y.line), Vec2(max(final.maxX, y.target.maxX), y.line)))
        }
        return result
    }
}
