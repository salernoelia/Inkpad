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

    mutating func bounds(of element: Element, geometry: ElementGeometry) -> (geometric: Rect?, painted: Rect?) {
        if let entry = entries[element.id], entry.element == element {
            return (entry.geometric, entry.painted)
        }
        let entry = Entry(element: element, geometric: geometry.bounds(of: element),
                          painted: geometry.styleBounds(of: element))
        entries[element.id] = entry
        return (entry.geometric, entry.painted)
    }

    mutating func removeAll() { entries.removeAll() }

    mutating func prune(keeping ids: Set<ElementID>) {
        entries = entries.filter { ids.contains($0.key) }
    }
}
