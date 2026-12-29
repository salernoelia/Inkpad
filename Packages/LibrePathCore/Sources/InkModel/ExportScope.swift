import InkGeometry

/// Which part of a drawing to export.
public enum ExportScope: Hashable, Sendable {
    case artboard
    /// These elements, which may sit inside groups.
    case selection(Set<ElementID>)
    case layer(LayerID)
}

extension Drawing {
    /// A drawing holding only what `scope` covers. With `trim` the page shrinks
    /// or grows to fit what is left; a selection is always trimmed.
    public func scoped(to scope: ExportScope, trim: Bool, textEngine: any TextLayoutEngine,
                       areaEngine: any PathBooleanEngine = UnavailablePathBooleanEngine()) -> Drawing {
        var result = finished
        switch scope {
        case .artboard:
            break
        case .selection(let ids):
            result.layers = result.layers.compactMap { layer in
                var layer = layer
                layer.elements = Self.picking(ids, from: layer.elements)
                // What was picked by hand is exported even if its layer is hidden.
                layer.visible = true
                return layer.elements.isEmpty ? nil : layer
            }
        case .layer(let id):
            result.layers = result.layers.filter { $0.id == id }
            for index in result.layers.indices { result.layers[index].visible = true }
        }
        guard let first = result.layers.first else { return result }
        if !result.layers.contains(where: { $0.id == result.activeLayerID }) { result.activeLayerID = first.id }

        var trimmed = trim
        if case .selection = scope { trimmed = true }
        guard trimmed else { return result }

        let geometry = ElementGeometry(drawing: result, textEngine: textEngine, areaEngine: areaEngine)
        let painted = Rect.union(result.layers.filter(\.visible).flatMap(\.elements).map { geometry.styleBounds(of: $0) })
        guard let painted, painted.width > 0, painted.height > 0 else { return result }
        let move = Transform.translation(-painted.minX, -painted.minY)
        for index in result.layers.indices {
            result.layers[index].elements = result.layers[index].elements.map { $0.transformed(move) }
        }
        result.size = painted.size
        return result
    }

    private static func picking(_ ids: Set<ElementID>, from elements: [Element]) -> [Element] {
        elements.flatMap { element -> [Element] in
            if ids.contains(element.id) { return [element] }
            if case .group(let children) = element.content { return picking(ids, from: children) }
            // A part of a replica stands for the whole of it.
            if element.replicator != nil, !picking(ids, from: element.children ?? []).isEmpty { return [element] }
            return []
        }
    }
}
