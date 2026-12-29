import InkGeometry
import Synchronization

/// Remembers what elements look like with their effects. Shared by everything
/// that draws or measures; entries are checked against the element, so they
/// never go stale.
public final class EffectCache: Sendable {
    public static let shared = EffectCache()

    private struct Key: Hashable {
        var element: ElementID
        /// Tells apart elements of different documents and tiles that happen to
        /// share a number.
        var effect: EffectID?
        var tolerance: Double
        var textEngine: ObjectIdentifier
        var areaEngine: ObjectIdentifier
        /// What is open for editing shows differently inside others as well.
        var source: ElementID?
    }

    private struct Entry {
        var source: Element
        var result: Element
        /// Tiles that were bent along, as they were then.
        var tiles: [PatternID: PatternTile]
    }

    private let entries = Mutex<[Key: Entry]>([:])
    private let limit: Int

    public init(limit: Int = 4096) { self.limit = limit }

    func result(for element: Element, geometry: ElementGeometry, compute: () -> Element) -> Element {
        let key = Key(element: element.id, effect: element.effects?.effects.first?.id, tolerance: geometry.tolerance,
                      textEngine: ObjectIdentifier(type(of: geometry.textEngine)),
                      areaEngine: ObjectIdentifier(type(of: geometry.areaEngine)), source: geometry.source)
        if let entry = entries.withLock({ $0[key] }), entry.source == element,
           entry.tiles.allSatisfy({ geometry.patterns[$0.key] == $0.value }) { return entry.result }
        let result = compute()
        let tiles = tiles(in: element, geometry: geometry)
        entries.withLock {
            if $0.count >= limit { $0.removeAll() }
            $0[key] = Entry(source: element, result: result, tiles: tiles)
        }
        return result
    }

    private func tiles(in element: Element, geometry: ElementGeometry) -> [PatternID: PatternTile] {
        var result: [PatternID: PatternTile] = [:]
        func visit(_ element: Element) {
            element.children?.forEach(visit)
            element.style?.masked?.forEach(visit)
            for id in element.style?.patternIDs ?? [] where result[id] == nil {
                guard let tile = geometry.patterns[id] else { continue }
                result[id] = tile
                tile.elements.forEach(visit)
            }
        }
        visit(element)
        return result
    }

    /// Drops everything, for instance after fonts are installed.
    public func invalidate() { entries.withLock { $0.removeAll() } }
}
