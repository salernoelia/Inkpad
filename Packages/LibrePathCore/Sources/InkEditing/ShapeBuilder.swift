import Foundation
import InkGeometry
import InkModel

/// How an area of the shape builder is shown.
public enum RegionState: Hashable, Sendable {
    case idle, picked, joined, removing, removed
}

/// Overlapping shapes taken apart into areas, some of which are being put together or taken away.
/// The drawing is only changed when the session ends.
public struct ShapeBuilderSession: Equatable, Sendable {
    /// Whether drags take areas away instead of joining them.
    public var removes = false
    /// Areas that become one shape each. The first of a group gives it its look.
    public internal(set) var groups: [[Int]] = []
    public internal(set) var removed: Set<Int> = []
    public var areaCount: Int { areas.count }

    var areas: RegionFinder.Areas
    /// What is taken apart, back to front.
    var sources: [Element]
    /// For every area the sources that paint it, back to front.
    var covers: [[Int]]
    /// The other way round: the areas of every source.
    var owned: [Set<Int>]

    public var touched: Bool { !groups.isEmpty || !removed.isEmpty }

    public static func == (a: Self, b: Self) -> Bool {
        a.removes == b.removes && a.groups == b.groups && a.removed == b.removed && a.sources == b.sources
    }

    init(sources: [Element], areas: RegionFinder.Areas) {
        self.sources = sources
        self.areas = areas
        var covers = Array(repeating: [Int](), count: areas.count)
        for (index, source) in sources.enumerated() {
            guard let style = source.style, style.fill != nil || source.contours.contains(where: \.closed),
                  let box = Rect.union(source.contours.map(\.bounds)) else { continue }
            for (area, point) in areas.points.enumerated()
            where box.contains(point) && PathData.contains(point, paths: source.contours, fillRule: style.fillRule) {
                covers[area].append(index)
            }
        }
        self.covers = covers
        owned = sources.indices.map { _ in [] }
        for (area, owners) in covers.enumerated() { for owner in owners { owned[owner].insert(area) } }
    }

    // MARK: Picking

    /// Everything a drag passed becomes one shape, along with the groups it touched.
    mutating func join(_ picked: [Int]) {
        guard let first = picked.first else { return }
        if picked.count == 1 {
            // A tap makes the area a shape of its own, or takes that back.
            if removed.remove(first) != nil { return }
            if let index = groups.firstIndex(where: { $0.contains(first) }) {
                if groups[index].count == 1 { groups.remove(at: index) }
                return
            }
            groups.append([first])
            return
        }
        var group = picked
        var known = Set(picked)
        for other in groups where !Set(other).isDisjoint(with: picked) { group += other.filter { known.insert($0).inserted } }
        groups.removeAll { !Set($0).isDisjoint(with: picked) }
        removed.subtract(group)
        groups.append(group)
    }

    mutating func remove(_ picked: [Int]) {
        if picked.count == 1, removed.remove(picked[0]) != nil { return }
        removed.formUnion(picked)
        groups = groups.map { $0.filter { !picked.contains($0) } }.filter { !$0.isEmpty }
    }

    // MARK: Result

    /// What is left of every source that does not stay as it was.
    var remainders: [(source: Element, contours: [PathData])] {
        let gone = removed.union(groups.flatMap { $0 })
        return sources.indices.compactMap { index in
            guard !owned[index].isDisjoint(with: gone) else { return nil }
            return (sources[index], areas.merged(owned[index].subtracting(gone)))
        }
    }

    /// The new shapes, each with the source it goes in front of.
    var built: [(element: Element, above: Int)] {
        groups.compactMap { group in
            let contours = areas.merged(Set(group))
            guard let first = group.first, !contours.isEmpty else { return nil }
            let touched = Set(group.flatMap { covers[$0] })
            // An area that nothing paints takes the look of the shapes around it.
            let around = areas.regions[first].lines.max().map { min($0, sources.count - 1) }
            guard let look = covers[first].last ?? touched.max() ?? around else { return nil }
            var style = sources[look].style?.appearance ?? Style()
            style.fillRule = .evenOdd
            style.stroke = style.stroke?.uniform
            var element = sources[look]
            element.effects = nil
            element.content = contours.count == 1 ? .path(contours[0], style) : .compoundPath(contours, style)
            return (element, touched.max() ?? look)
        }
    }
}

extension Editor {
    /// Beyond this many areas nobody could tell them apart, and taking them apart takes too long.
    static let areaLimit = 2000

    /// The shapes to take apart: the selected ones, or else all on the active layer that overlap.
    private var builderSources: [Element] {
        func usable(_ element: Element) -> Bool {
            switch element.content {
            case .path, .compoundPath: element.style?.masked == nil && element.style?.paintsAnything == true
            default: false
            }
        }
        if !selection.isEmpty { return selectedTopLevel.filter(usable) }
        guard drawing.activeLayer.isEditable else { return [] }
        let all = drawing.activeLayer.elements.filter(usable).map { ($0, geometry.bounds(of: $0)) }
        return all.enumerated().filter { i, item in
            all.enumerated().contains { j, other in
                i != j && item.1.flatMap { box in other.1.map(box.intersects) } == true
            }
        }.map(\.element.0)
    }

    func beginShapeBuilder() {
        guard tool == .shapeBuilder, shapeBuilder == nil else { return }
        let sources = builderSources.map(flat)
        guard !sources.isEmpty else { return publishToolState() }
        var lines: [RegionFinder.Line] = []
        for source in sources {
            for var contour in source.contours {
                // A filled path left open is painted as if it were closed.
                if source.style?.fill != nil { contour.closed = true }
                lines.append(RegionFinder.Line(contour, gap: 1 / viewScale))
            }
        }
        let finder = RegionFinder(lines: lines, flatness: min(0.05, 0.25 / viewScale))
        guard finder.areaCount <= Self.areaLimit else {
            onRequest?(.explainTooComplex)
            return publishToolState()
        }
        let areas = finder.areas()
        if areas.count > 0 { shapeBuilder = ShapeBuilderSession(sources: sources, areas: areas) }
        publishToolState()
    }

    public func setBuilderRemoves(_ removes: Bool) {
        shapeBuilder?.removes = removes
        publishToolState()
    }

    /// Joins everything into one shape, as a drag across all of it would.
    public func joinAllAreas() {
        guard let session = shapeBuilder else { return }
        shapeBuilder?.join(Array(0..<session.areaCount))
        refreshBuilderPreview()
    }

    /// Ends the session. Doing something else keeps what was built, as its tick does.
    public func finishShapeBuilder(apply: Bool = true) {
        guard let session = shapeBuilder else { return }
        shapeBuilder = nil
        cancelGesture()
        var change = ChangeSet()
        change.dirty = previewBounds()
        change.selectionChanged = true
        change.toolStateChanged = true
        preview = Preview()
        if apply, session.touched {
            liveShape = nil
            edit("Build Shape") { build(session) }
        }
        notify(change)
    }

    /// Ends the session from its bar or the keyboard, and leaves the tool.
    public func closeShapeBuilder(apply: Bool) {
        finishShapeBuilder(apply: apply)
        if tool == .shapeBuilder { tool = .select }
        publishToolState()
    }

    private func build(_ session: ShapeBuilderSession) {
        var made: Set<ElementID> = []
        // From front to back, so that the places further back stay where they are.
        for (element, above) in session.built.sorted(by: { $0.above > $1.above }) {
            let new = drawing.assigningNewIDs(to: element)
            if let position = drawing.position(of: session.sources[above].id) {
                drawing.layers[position.layer].elements.insert(new, at: position.index + 1)
                made.insert(new.id)
            } else {
                made.insert(drawing.append(new))
            }
        }
        var kept: Set<ElementID> = []
        for (source, rest) in session.remainders {
            if rest.isEmpty {
                drawing.removeAnywhere([source.id])
            } else {
                drawing.modify(source.id) { $0 = Self.shape(source, with: rest) }
                kept.insert(source.id)
            }
        }
        selection = Selection(elements: made.isEmpty ? kept : made)
    }

    private static func shape(_ source: Element, with contours: [PathData]) -> Element {
        var result = source
        var style = source.style ?? Style()
        style.fillRule = .evenOdd
        style.stroke = style.stroke?.uniform
        result.content = contours.count == 1 ? .path(contours[0], style) : .compoundPath(contours, style)
        return result
    }

    /// Starts over when the shapes are no longer what was taken apart.
    func sanitizeShapeBuilder() {
        guard let session = shapeBuilder else { return }
        if session.sources.contains(where: { source in drawing.position(of: source.id).map { flat(drawing[$0]) } != source }) {
            shapeBuilder = nil
            preview = Preview()
            beginShapeBuilder()
        } else {
            refreshBuilderPreview()
        }
    }

    /// Shows the drawing as it would be built now.
    func refreshBuilderPreview() {
        guard let session = shapeBuilder else { return }
        var change = ChangeSet()
        change.dirty = previewBounds()
        var next = Preview()
        for (source, rest) in session.remainders {
            next.replacements[source.id] = rest.isEmpty ? Element(id: source.id, content: .group([])) : Self.shape(source, with: rest)
        }
        next.additions = session.built.map(\.element)
        preview = next
        change.dirty = Rect.union(change.dirty, previewBounds())
        change.selectionChanged = true
        change.toolStateChanged = true
        notify(change)
    }

    // MARK: Pointer

    func beganBuilding(_ event: PointerEvent) -> Gesture.Kind {
        guard let session = shapeBuilder, let area = session.areas.index(at: event.location) else { return .tap }
        return .build([area], removes: session.removes != event.modifiers.alternate)
    }

    /// Adds the areas between two places of the pointer.
    func passed(_ picked: [Int], from a: Vec2, to b: Vec2) -> [Int] {
        guard let session = shapeBuilder else { return picked }
        var picked = picked
        let steps = max(1, Int(a.distance(to: b) * viewScale / 4))
        for i in 1...steps {
            guard let area = session.areas.index(at: a.lerp(to: b, Double(i) / Double(steps))), !picked.contains(area) else { continue }
            picked.append(area)
        }
        return picked
    }

    func endBuilding(_ picked: [Int], removes: Bool) {
        if removes { shapeBuilder?.remove(picked) } else { shapeBuilder?.join(picked) }
        refreshBuilderPreview()
    }

    /// Beside the areas, a tap brings in another shape.
    func tapBuilder(_ event: PointerEvent) {
        guard let pick = pickElement(at: event.location), !selection.contains(pick.element) else { return }
        let known = selection.isEmpty ? Set(shapeBuilder?.sources.map(\.id) ?? []) : []
        finishShapeBuilder()
        selection.elements.formUnion(known.filter { drawing.find($0) != nil })
        selection.elements.insert(pick.element)
        selection.nodes = []
        notifySelection()
        beginShapeBuilder()
    }

    // MARK: Overlay

    func appendAreas(to result: inout [OverlayPrimitive]) {
        guard let session = shapeBuilder else { return }
        var picked: [Int] = []
        var removes = false
        if case .build(let areas, let taking) = gesture?.kind { (picked, removes) = (areas, taking) }
        let removed = session.removed, joined = Set(session.groups.flatMap { $0 })
        for (index, region) in session.areas.regions.enumerated() {
            let state: RegionState = if picked.contains(index) {
                removes ? .removing : .picked
            } else if removed.contains(index) { .removed } else { joined.contains(index) ? .joined : .idle }
            result.append(.region([region.outer] + region.holes, state))
        }
    }
}
