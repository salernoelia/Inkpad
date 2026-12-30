import InkGeometry
import InkModel

/// Remembers element bounds. An entry is valid while the element is unchanged;
/// comparing untouched elements is cheap because their storage is shared.
struct BoundsCache {
    private struct Entry {
        var element: Element
        var geometric: Rect?
        var painted: Rect?
    }

    private var entries: [ElementID: Entry] = [:]
    /// Kept apart, so that asking where something is does not work out what it paints.
    private var outlines: [ElementID: (element: Element, bounds: Rect?)] = [:]

    mutating func geometricBounds(of element: Element, geometry: ElementGeometry) -> Rect? {
        guard element.isPlain else { return geometry.bounds(of: element) }
        if let entry = outlines[element.id], entry.element == element { return entry.bounds }
        let bounds = geometry.bounds(of: element)
        outlines[element.id] = (element, bounds)
        return bounds
    }

    mutating func bounds(of element: Element, geometry: ElementGeometry) -> (geometric: Rect?, painted: Rect?) {
        if let entry = entries[element.id], entry.element == element {
            return (entry.geometric, entry.painted)
        }
        let entry = Entry(element: element, geometric: geometry.bounds(of: element),
                          painted: geometry.styleBounds(of: element))
        entries[element.id] = entry
        return (entry.geometric, entry.painted)
    }

    mutating func removeAll() {
        entries.removeAll()
        outlines.removeAll()
    }

    mutating func prune(keeping ids: Set<ElementID>) {
        entries = entries.filter { ids.contains($0.key) }
        outlines = outlines.filter { ids.contains($0.key) }
    }
}

extension Element {
    /// Whether its bounds follow from the element alone: no fonts, images,
    /// patterns or effects have a say in them.
    var isPlain: Bool {
        guard effects == nil else { return false }
        switch content {
        case .path(_, let style), .compoundPath(_, let style): return style.stroke?.brush == nil
        case .group(let children): return children.allSatisfy(\.isPlain)
        case .text, .textOnPath, .image, .replica: return false
        }
    }
}
