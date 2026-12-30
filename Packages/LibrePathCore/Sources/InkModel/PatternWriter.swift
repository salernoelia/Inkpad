import Foundation
import InkGeometry

extension ElementGeometry {
    /// The element with its effects and the patterns they were applied to
    /// written out as plain outlines, so that nothing is left to adjust. Tiles
    /// at the edge are cut there instead of being hidden behind a mask.
    ///
    /// Only pictures, shadows and the like, which have no outline to cut, still
    /// get a mask, and patterns finer than `PatternWriter.tileLimit` stay.
    public func writtenOut(_ element: Element) -> Element {
        guard element.effects?.isActive == true else { return resolved(element) }
        var marking = self
        marking.marksTiles = true
        var writer = PatternWriter(geometry: self)
        return writer.write(marking.resolved(element))
    }

    /// The element with its patterned fill and brush written out in the same
    /// way, or nothing when there is none that can be. Effects have to be
    /// written out with them, or they would treat every tile as a shape.
    public func patternsWrittenOut(_ element: Element) -> Element? {
        guard let style = element.style, !style.patternIDs.isEmpty else { return nil }
        var geometry = self
        for (id, tile) in PatternTile.presets where geometry.patterns[id] == nil { geometry.patterns[id] = tile }
        let result: Element
        if element.effects?.isActive == true {
            result = geometry.writtenOut(element)
        } else {
            var plain = element
            plain.effects = nil
            // Letters can only be filled with tiles as outlines.
            if style.fill?.pattern != nil { plain = EffectResolver(geometry: geometry).lowered(plain) }
            var writer = PatternWriter(geometry: geometry)
            let written = writer.write(plain)
            guard written != plain else { return nil }
            result = written
        }
        return result
    }
}

struct PatternWriter {
    /// Most tiles written out for one element.
    static let tileLimit = 20_000
    /// Tells tiles an effect has bent from what the shape masked before.
    static let tileID = ElementID(.max)

    var geometry: ElementGeometry
    private var tilesLeft = Self.tileLimit

    init(geometry: ElementGeometry) { self.geometry = geometry }

    mutating func write(_ element: Element) -> Element {
        if let children = element.children {
            var result = element
            result.setChildren(children.map { write($0) })
            return result
        }
        switch element.content {
        case .path, .compoundPath: return writeShape(element)
        default: return element
        }
    }

    /// The same without a pattern that is being written out, so that a tile
    /// filled with itself comes to an end.
    private mutating func write(_ elements: [Element], without pattern: PatternID?) -> [Element] {
        let patterns = geometry.patterns
        if let pattern { geometry.patterns[pattern] = nil }
        defer { geometry.patterns = patterns }
        return elements.map { write($0) }
    }

    private mutating func writeShape(_ element: Element) -> Element {
        guard var style = element.style else { return element }
        var tiles: [Element] = []
        var isPatterned = false
        if case .pattern(let use) = style.fill {
            if geometry.patterns[use.pattern] == nil {
                // Paints nothing, as in a tile that is filled with itself.
                style.fill = nil
                style.fillTransform = nil
            } else if let cells = cells(of: use, style: style, in: element.contours) {
                isPatterned = true
                tiles = write(cells, without: use.pattern)
                style.fill = nil
                style.fillTransform = nil
            }
        }
        let masked = style.masked ?? []
        let bent = masked.filter { $0.id == Self.tileID }
        if !bent.isEmpty {
            isPatterned = true
            tiles += write(bent, without: nil)
        }
        let rest = masked.filter { $0.id != Self.tileID }
        style.masked = rest.isEmpty && !bent.isEmpty ? nil : style.masked.map { _ in write(rest, without: nil) }

        var plain = element
        plain.style = style
        if isPatterned {
            guard let cutter = TileCutter(element.contours, rule: style.fillRule, geometry: geometry) else {
                // Without a way to cut them the tiles stay whole behind the shape.
                style.masked = tiles + (style.masked ?? [])
                plain.style = style
                return plain
            }
            tiles = cutter.cut(tiles)
        }
        // A brush paints its tiles over everything else.
        var strokes: [Element] = []
        if let brush = style.stroke?.brush, let stroke = geometry.brushed(plain), stroke.elements.count <= tilesLeft {
            tilesLeft -= stroke.elements.count
            strokes = write(stroke.elements, without: brush.pattern)
            plain.style?.stroke = nil
        }
        guard !tiles.isEmpty || !strokes.isEmpty else { return plain }
        plain.opacity = 1
        plain.blendMode = .normal
        plain.shadow = nil
        var result = element
        result.content = .group(tiles + (plain.style?.paintsAnything == true ? [plain] : []) + strokes)
        return result
    }

    /// The tiles that can show in a shape, where they are drawn.
    private mutating func cells(of use: PatternFill, style: Style, in contours: [PathData]) -> [Element]? {
        guard let tile = geometry.patterns[use.pattern], let bounds = Rect.union(contours.map(\.bounds)) else { return nil }
        let placement = style.fillTransform?.transform ?? .translation(bounds.origin)
        guard let inverse = placement.inverted() else { return nil }
        let range = use.cells(covering: inverse.apply(bounds), size: tile.size)
        // Many of these can lie outside when the tiles are turned or slanted.
        let count = range.columns.count.multipliedReportingOverflow(by: range.rows.count)
        guard !count.overflow, count.partialValue <= Self.tileLimit * 10 else { return nil }
        let stamp = TileStamp(tile, placement: placement, geometry: geometry)
        guard let box = Rect.union(stamp.elements.map(geometry.styleBounds)) else { return [] }
        var places: [Transform] = []
        for row in range.rows {
            for column in range.columns {
                let place = use.cell(column: column, row: row, size: tile.size).concatenating(placement)
                if place.apply(box).intersects(bounds) { places.append(place) }
            }
        }
        guard places.count <= tilesLeft else { return nil }
        tilesLeft -= places.count
        return places.flatMap(stamp.placed)
    }
}

/// The artwork of a tile, to be put down many times.
struct TileStamp {
    let elements: [Element]
    /// Moving an object leaves the width of its lines alone, but the lines of a
    /// tile grow with it, so as shapes they are right at any size.
    private let outlined: [Element]

    init(_ tile: PatternTile, placement: Transform, geometry: ElementGeometry) {
        elements = tile.elements.map(EffectResolver(geometry: geometry).lowered)
        var finer = geometry
        finer.tolerance /= max(1, hypot(placement.a, placement.b), hypot(placement.c, placement.d))
        outlined = elements.map(EffectResolver(geometry: finer).outliningStrokes)
    }

    func placed(_ place: Transform) -> [Element] {
        let keepsSize = abs(hypot(place.a, place.b) - 1) < 1e-6 && abs(hypot(place.c, place.d) - 1) < 1e-6
            && abs(place.a * place.c + place.b * place.d) < 1e-6
        return (keepsSize ? elements : outlined).map { $0.transformed(place) }
    }
}

/// Cuts artwork along the outline of a shape.
private struct TileCutter {
    /// The shape without overlaps, for either fill rule.
    private let area: [PathData]
    private let bounds: Rect
    private let geometry: ElementGeometry

    init?(_ contours: [PathData], rule: FillRule, geometry: ElementGeometry) {
        area = geometry.areaEngine.combine([(contours, rule)], .union)
        guard let bounds = Rect.union(area.map(\.bounds)) else { return nil }
        self.bounds = bounds
        self.geometry = geometry
    }

    private init(area: [PathData], bounds: Rect, geometry: ElementGeometry) {
        self.area = area
        self.bounds = bounds
        self.geometry = geometry
    }

    /// What is left of each element, in the same order.
    func cut(_ elements: [Element]) -> [Element] {
        var result: [Element?] = Array(repeating: nil, count: elements.count)
        let boxes = elements.map(geometry.styleBounds)
        cut(elements, boxes, boxes.indices.filter { boxes[$0]?.intersects(bounds) == true }, into: &result)
        return result.compactMap(\.self)
    }

    /// Goes on with ever smaller parts of the shape, since cutting takes longer
    /// the more of an outline there is.
    private func cut(_ elements: [Element], _ boxes: [Rect?], _ indices: [Int], into result: inout [Element?]) {
        guard let around = Rect.union(indices.map { boxes[$0] }) else { return }
        guard area.contains(where: { $0.intersects(around) }) else {
            // All of them are inside, or all outside.
            if contains(around.center) { for i in indices { result[i] = elements[i] } }
            return
        }
        guard indices.count > 4, area.reduce(0, { $0 + $1.nodes.count }) > 12 else {
            for i in indices { result[i] = cut(elements[i]) }
            return
        }
        let wide = around.width > around.height
        func position(_ i: Int) -> Double { boxes[i].map { wide ? $0.midX : $0.midY } ?? 0 }
        let sorted = indices.sorted { position($0) < position($1) }
        for half in [sorted[..<(sorted.count / 2)], sorted[(sorted.count / 2)...]] {
            guard let part = Rect.union(half.map { boxes[$0] }) else { continue }
            // The new edges stay clear of everything that is cut there.
            let window = part.expanded(by: 1 + max(part.width, part.height) / 100)
            let inside = geometry.areaEngine.combine([(area, .evenOdd), ([.rectangle(window)], .nonZero)], .intersection)
            guard let bounds = Rect.union(inside.map(\.bounds)) else { continue }
            TileCutter(area: inside, bounds: bounds, geometry: geometry).cut(elements, boxes, Array(half), into: &result)
        }
    }

    private func contains(_ point: Vec2) -> Bool { PathData.contains(point, paths: area, fillRule: .evenOdd) }

    private func cut(_ element: Element) -> Element? {
        guard let box = geometry.styleBounds(of: element), box.intersects(bounds) else { return nil }
        guard area.contains(where: { $0.intersects(box) }) else { return contains(box.center) ? element : nil }
        // A shadow is cast by the whole and then cut.
        guard element.shadow == nil else { return masked(element) }
        switch element.content {
        case .group(let children):
            let kept = children.compactMap { cut($0) }
            return kept.isEmpty ? nil : element.regrouped(kept)
        case .path(_, let style), .compoundPath(_, let style):
            return cutShape(element, style)
        case .image, .text, .textOnPath, .replica:
            return masked(element)
        }
    }

    private func cutShape(_ element: Element, _ style: Style) -> Element? {
        let contours = element.contours
        if style.masked != nil {
            // The mask itself can be made smaller when it paints nothing.
            guard style.fill == nil, style.visibleStroke == nil else { return masked(element) }
            return shape(intersection(contours, .nonZero), style)
        }
        var parts: [Element] = []
        if let fill = style.fill {
            var placement = style.fillTransform
            if placement == nil, let gradient = fill.gradient, let box = Rect.union(contours.map(\.bounds)) {
                placement = .default(for: box, centered: gradient.kind == .radial)
            }
            if let part = shape(intersection(contours, style.fillRule), Style(fill: fill, fillTransform: placement)) {
                parts.append(part)
            }
        }
        if let line = style.visibleStroke {
            let outline = geometry.areaEngine.strokeArea(contours, line, tolerance: geometry.tolerance)
            if let part = shape(intersection(outline, .evenOdd), Style(fill: .color(line.color))) { parts.append(part) }
        }
        guard let first = parts.first else { return nil }
        var result = element
        result.content = parts.count == 1 ? first.content : .group(parts)
        return result
    }

    private func intersection(_ contours: [PathData], _ rule: FillRule) -> [PathData] {
        geometry.areaEngine.combine([(contours, rule), (area, .evenOdd)], .intersection)
    }

    private func shape(_ contours: [PathData], _ style: Style) -> Element? {
        guard let first = contours.first else { return nil }
        var style = style
        style.fillRule = .evenOdd
        return Element(content: contours.count == 1 ? .path(first, style) : .compoundPath(contours, style))
    }

    private func masked(_ element: Element) -> Element? { shape(area, Style(masked: [element])) }
}
