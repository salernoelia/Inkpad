import Foundation
import InkGeometry
import InkModel

/// The lines that can close an area off, and the areas picked between them.
struct AreaSearch {
    var finder: RegionFinder
    /// The top-level element each of the finder's lines belongs to.
    var owners: [ElementID]
    var found: [(point: Vec2, region: RegionFinder.Region)] = []

    /// Takes the area at `point`, unless it has been taken already.
    mutating func take(at point: Vec2) {
        guard !found.contains(where: { $0.region.contains(point) }),
              let region = finder.region(at: point),
              !found.contains(where: { $0.region.outer == region.outer }) else { return }
        found.append((point, region))
    }
}

extension Editor {
    /// What areas are filled with.
    public var areaColor: InkColor { areaColor(for: defaults.fill) }

    func areaColor(for fill: Fill?) -> InkColor {
        fill?.color ?? InkColor(red: 0.176, green: 0.373, blue: 0.937)
    }

    /// A white fill on a white page would look like nothing happened, so areas
    /// start out in another colour until one is chosen.
    func swapAreaFill(leaving previous: ToolKind) {
        if tool == .areaFill {
            selection.clear()
            if defaults.fill == nil || defaults.fill == .color(.white) {
                let standIn = Fill.color(areaColor(for: nil))
                fillBeforeArea = (defaults.fill, standIn)
                defaults.fill = standIn
            }
        } else if previous == .areaFill, let kept = fillBeforeArea {
            if defaults.fill == kept.standIn { defaults.fill = kept.saved }
            fillBeforeArea = nil
        }
    }

    func areaSearchOfDrawing() -> AreaSearch {
        var lines: [RegionFinder.Line] = []
        var owners: [ElementID] = []
        func visit(_ element: Element, owner: ElementID) {
            let element = flat(element)
            if element.replicator != nil {
                visit(drawing.expanded(element), owner: owner)
            } else if let children = element.children {
                for child in children { visit(child, owner: owner) }
            } else if let stroke = element.style?.visibleStroke {
                // Only drawn lines bound an area, so that areas filled earlier
                // do not get in the way.
                if case .textOnPath = element.content { return }
                for contour in element.contours {
                    lines.append(RegionFinder.Line(contour, gap: max(stroke.width, 8 / viewScale)))
                    owners.append(owner)
                }
            }
        }
        for layer in drawing.workingLayers where layer.visible {
            for element in layer.elements { visit(element, owner: element.id) }
        }
        return AreaSearch(finder: RegionFinder(lines: lines, flatness: min(0.1, 0.25 / viewScale)), owners: owners)
    }

    func areaElement(_ region: RegionFinder.Region) -> Element {
        let style = Style(fill: .color(areaColor), fillRule: .evenOdd)
        let content: Element.Content = region.holes.isEmpty
            ? .path(region.outer, style) : .compoundPath([region.outer] + region.holes, style)
        return Element(content: content)
    }

    /// Fills the areas picked, as one step.
    func fillAreas(_ search: AreaSearch) {
        guard !search.found.isEmpty else {
            onRequest?(.explainNoArea)
            return
        }
        edit("Fill Area") {
            for (point, region) in search.found {
                showLines(around: region)
                if let id = filledArea(at: point, like: region) {
                    drawing.modify(id) { $0.style?.fill = .color(areaColor) }
                } else {
                    insertArea(region, at: point, under: Set(region.lines.map { search.owners[$0] }))
                }
            }
            selection.clear()
        }
    }

    /// Open lines such as spirals take the white fill new shapes get, which
    /// hides the lines beneath them. Areas are bounded by those too, so the
    /// white goes and they show.
    private func showLines(around region: RegionFinder.Region) {
        guard let area = region.outer.bounds else { return }
        for l in drawing.layers.indices where drawing.layers[l].isEditable {
            for (i, element) in drawing.layers[l].elements.enumerated() {
                guard element.style?.fill == .color(.white), element.style?.visibleStroke != nil,
                      element.style?.masked == nil, !element.contours.isEmpty,
                      element.contours.allSatisfy({ !$0.closed }),
                      element.contours.contains(where: { $0.bounds?.intersects(area) == true }) else { continue }
                drawing.layers[l].elements[i].style?.fill = nil
            }
        }
    }

    /// An area filled before that is the one found again, to be recoloured.
    private func filledArea(at point: Vec2, like region: RegionFinder.Region) -> ElementID? {
        guard let bounds = region.outer.bounds else { return nil }
        for layer in drawing.layers.reversed() where layer.isEditable {
            for element in layer.elements.reversed() {
                guard let style = element.style, style.fill != nil, style.stroke == nil,
                      PathData.contains(point, paths: element.contours, fillRule: style.fillRule),
                      let other = element.contours.first?.bounds else { continue }
                let close = abs(other.minX - bounds.minX) < 1.5 && abs(other.minY - bounds.minY) < 1.5
                    && abs(other.maxX - bounds.maxX) < 1.5 && abs(other.maxY - bounds.maxY) < 1.5
                return close ? element.id : nil
            }
        }
        return nil
    }

    /// Puts the colour under the lines around it, so they stay whole, but over
    /// anything filled that would hide it.
    private func insertArea(_ region: RegionFinder.Region, at point: Vec2, under owners: Set<ElementID>) {
        let element = drawing.assigningNewIDs(to: areaElement(region))
        let positions = owners.compactMap { drawing.position(of: $0) }
        let order = { (p: Drawing.Position) in (p.layer, p.index) }
        guard let lowest = positions.min(by: { order($0) < order($1) }),
              let highest = positions.max(by: { order($0) < order($1) }) else {
            _ = drawing.append(element)
            return
        }
        var cover: Drawing.Position?
        for l in lowest.layer...highest.layer where drawing.layers[l].visible {
            for (i, other) in drawing.layers[l].elements.enumerated()
            where (l, i) >= order(lowest) && (l, i) <= order(highest) && paints(other, at: point) {
                cover = Drawing.Position(layer: l, index: i)
            }
        }
        var target = (layer: lowest.layer, index: lowest.index)
        if let cover {
            target = (cover.layer, cover.index + 1)
            // A shape with both a fill and a line is taken apart, so that the
            // colour can go between them.
            var line = drawing.layers[cover.layer].elements[cover.index]
            if drawing.layers[cover.layer].isEditable, line.opacity == 1, line.blendMode == .normal,
               line.shadow == nil, line.style?.fill != nil, line.style?.visibleStroke != nil,
               line.style?.masked == nil {
                var under = line
                under.style?.stroke = nil
                line.style?.fill = nil
                drawing.layers[cover.layer].elements[cover.index] = line
                drawing.layers[cover.layer].elements.insert(drawing.assigningNewIDs(to: under), at: cover.index)
            }
        }
        if drawing.layers[target.layer].isEditable {
            drawing.layers[target.layer].elements.insert(element, at: target.index)
        } else {
            _ = drawing.append(element)
        }
    }

    /// Whether something solid is painted at `point`.
    private func paints(_ element: Element, at point: Vec2) -> Bool {
        let element = flat(element)
        if element.replicator != nil { return paints(drawing.expanded(element), at: point) }
        if let children = element.children { return children.contains { paints($0, at: point) } }
        if case .image = element.content {
            guard let corners = geometry.frameCorners(of: element) else { return false }
            return PathData(points: corners, closed: true).contains(point)
        }
        guard let style = element.style, style.fill != nil else { return false }
        return PathData.contains(point, paths: element.contours, fillRule: style.fillRule)
    }
}
