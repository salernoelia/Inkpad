import InkGeometry
import InkModel

/// Access to elements at any group depth.
extension Element {
    func find(_ target: ElementID) -> Element? {
        if id == target { return self }
        for child in children ?? [] {
            if let hit = child.find(target) { return hit }
        }
        return nil
    }

    /// Applies `body` to the element or descendant with the given identifier.
    @discardableResult
    mutating func modify(_ target: ElementID, _ body: (inout Element) -> Void) -> Bool {
        if id == target {
            body(&self)
            return true
        }
        guard var children else { return false }
        for i in children.indices where children[i].modify(target, body) {
            content = .group(children)
            return true
        }
        return false
    }

    /// Removes matching descendants. Returns nil when nothing is left.
    func removing(_ ids: Set<ElementID>) -> Element? {
        if ids.contains(id) { return nil }
        guard let children else { return self }
        let kept = children.compactMap { $0.removing(ids) }
        if kept.isEmpty { return nil }
        if kept == children { return self }
        var result = self
        result.content = .group(kept)
        return result
    }

    var allIDs: Set<ElementID> {
        var result: Set<ElementID> = [id]
        for child in children ?? [] { result.formUnion(child.allIDs) }
        return result
    }
}

extension Drawing {
    /// An element at any depth, with the position of its top-level ancestor.
    func locate(_ id: ElementID) -> (element: Element, position: Position)? {
        if let position = position(of: id) { return (self[position], position) }
        for (l, layer) in layers.enumerated() {
            for (i, element) in layer.elements.enumerated() where element.isGroup {
                if let hit = element.find(id) { return (hit, Position(layer: l, index: i)) }
            }
        }
        return nil
    }

    public func find(_ id: ElementID) -> Element? { locate(id)?.element }

    /// The top-level element that is or contains `id`.
    public func topLevelID(of id: ElementID) -> ElementID? {
        locate(id).map { self[$0.position].id }
    }

    mutating func modify(_ id: ElementID, _ body: (inout Element) -> Void) {
        guard let position = locate(id)?.position else { return }
        self[position].modify(id, body)
    }

    mutating func removeAnywhere(_ ids: Set<ElementID>) {
        guard !ids.isEmpty else { return }
        for l in layers.indices {
            let elements = layers[l].elements
            let kept = elements.compactMap { $0.removing(ids) }
            if kept != elements { layers[l].elements = kept }
        }
    }
}
