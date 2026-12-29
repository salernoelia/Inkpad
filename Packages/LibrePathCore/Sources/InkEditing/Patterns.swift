import Foundation
import InkGeometry
import InkModel

public enum TileHandle: Hashable, Sendable {
    /// Moves the tiles along a path.
    case brush
    case offset, scale, rotate, gapX, gapY
}

/// Editing a tile by itself, on a layer that stands in for the drawing.
public struct TileEdit: Equatable, Sendable {
    public var pattern: PatternID
    public var layer: LayerID
    public var name: String
    public var size: Size2
    var previousLayer: LayerID
    var previousSelection: Set<ElementID>
    /// The artwork as it was put on the layer, and the tile it came from,
    /// which a ready-made one only has once it is used or changed.
    var opened: [Element]
    var original: PatternTile?
    /// The fill to go back to, and the plain one used here instead of it.
    var fill: (saved: Fill?, standIn: Fill)?

    public static func == (a: TileEdit, b: TileEdit) -> Bool { a.layer == b.layer && a.pattern == b.pattern }
}

/// The one tile of a filled shape that carries the handles.
public struct KeyTile: Equatable, Sendable {
    public var element: ElementID
    public var fill: PatternFill
    public var size: Size2
    /// Maps pattern space into the document.
    public var placement: Transform
    var column: Int
    var row: Int
    /// The tile's corner in pattern space.
    var origin: Vec2

    /// Corners in the document, clockwise from the top left.
    public var corners: [Vec2] {
        [origin, origin + Vec2(size.width, 0), origin + Vec2(size.width, size.height), origin + Vec2(0, size.height)]
            .map(placement.apply)
    }

    public var center: Vec2 { placement.apply(origin + Vec2(size.width / 2, size.height / 2)) }
}

private extension Element {
    func replacingPattern(_ id: PatternID, with other: PatternID) -> Element {
        var result = self
        if var style = result.style {
            if case .pattern(var fill) = style.fill, fill.pattern == id {
                fill.pattern = other
                style.fill = .pattern(fill)
            }
            if style.stroke?.brush?.pattern == id { style.stroke?.brush?.pattern = other }
            result.style = style
        }
        if let children = result.children { result.setChildren(children.map { $0.replacingPattern(id, with: other) }) }
        return result
    }
}

extension Editor {
    // MARK: Library

    public var canMakePattern: Bool { !selectedElements.isEmpty && tileEdit == nil }

    /// Turns the selection into a tile and picks it for the next fill.
    public func makePattern() {
        let elements = selectedElements
        guard tileEdit == nil, let bounds = geometry.bounds(of: elements), bounds.width > 0, bounds.height > 0 else { return }
        let id = PatternID.fresh()
        let move = Transform.translation(-bounds.minX, -bounds.minY)
        var number = drawing.patterns.count + 1
        while drawing.patterns.values.contains(where: { $0.name == "Pattern \(number)" }) { number += 1 }
        edit("Make Pattern") {
            drawing.patterns[id] = PatternTile(name: "Pattern \(number)",
                                               elements: elements.map { $0.transformed(move) },
                                               size: Size2(max(2, bounds.width), max(2, bounds.height)))
        }
        defaults.fill = .pattern(PatternFill(pattern: id))
        publishToolState()
    }

    /// Copies a tile, ready-made ones too. What is selected and filled with it
    /// takes the copy, which can then be changed on its own.
    @discardableResult
    public func duplicatePattern(_ id: PatternID) -> PatternID? {
        guard tileEdit == nil, var tile = drawing.patterns[id] ?? PatternTile.preset(id) else { return nil }
        let copy = PatternID.fresh()
        let taken = Set(drawing.patterns.values.map(\.name))
        let base = tile.name.replacing(#/ copy( \d+)?$/#, with: "") + " copy"
        var number = 2
        tile.name = base
        while taken.contains(tile.name) {
            tile.name = "\(base) \(number)"
            number += 1
        }
        edit("Duplicate Pattern") {
            drawing.patterns[copy] = tile
            for element in selectedElements {
                drawing.modify(element.id) { $0 = $0.replacingPattern(id, with: copy) }
            }
        }
        if case .pattern(var fill) = defaults.fill, fill.pattern == id {
            fill.pattern = copy
            defaults.fill = .pattern(fill)
        }
        if defaults.stroke.brush?.pattern == id { defaults.stroke.brush?.pattern = copy }
        publishToolState()
        return copy
    }

    /// Writes a changed tile, which shows on every shape that uses it.
    public func setPattern(_ id: PatternID, to tile: PatternTile, name: String) {
        guard tileEdit == nil, drawing.patterns[id] ?? PatternTile.preset(id) != tile else { return }
        edit(name) { drawing.patterns[id] = tile }
    }

    /// Removes a tile; shapes that used it turn grey.
    public func deletePattern(_ id: PatternID) {
        guard drawing.patterns[id] != nil, tileEdit == nil else { return }
        let grey = Fill.color(InkColor(white: 0.7))
        func stripped(_ element: Element) -> Element {
            var result = element
            if var style = result.style {
                if style.fill?.pattern?.pattern == id {
                    style.fill = grey
                    style.fillTransform = nil
                }
                if style.stroke?.brush?.pattern == id { style.stroke?.brush = nil }
                style.masked = style.masked?.map(stripped)
                result.style = style
            }
            if let children = result.children { result.setChildren(children.map(stripped)) }
            return result
        }
        if defaults.fill?.pattern?.pattern == id { defaults.fill = grey }
        if defaults.stroke.brush?.pattern == id { defaults.stroke.brush = nil }
        edit("Delete Pattern", everywhere: true) {
            drawing.patterns[id] = nil
            for l in drawing.layers.indices { drawing.layers[l].elements = drawing.layers[l].elements.map(stripped) }
        }
    }

    /// Adds the ready-made tiles that `element` refers to.
    func adoptPatterns(of element: Element) {
        element.forEachDescendant {
            for id in $0.style?.patternIDs ?? [] where drawing.patterns[id] == nil {
                drawing.patterns[id] = PatternTile.preset(id)
            }
        }
    }

    // MARK: Key tile

    /// Handles show on the one selected shape that has a pattern.
    public var keyTile: KeyTile? {
        let selection = displayedSelection
        guard tool.isSelection, tileEdit == nil, selection.count == 1, let id = selection.elements.first else { return nil }
        let element = preview.replacements.values.lazy.compactMap { $0.find(id) }.first ?? drawing.find(id)
        return element.flatMap(keyTile(of:))
    }

    func keyTile(of element: Element) -> KeyTile? {
        // Bent tiles have no straight box to hang handles on.
        guard !isBent(element), let style = element.style, case .pattern(let fill) = style.fill,
              let tile = drawing.patterns[fill.pattern] ?? PatternTile.preset(fill.pattern),
              let bounds = geometry.bounds(of: element) else { return nil }
        let placement = style.fillTransform?.transform
            ?? .translation(Rect.union(element.contours.map(\.bounds))?.origin ?? bounds.origin)
        guard let inverse = placement.inverted() else { return nil }
        // The cell nearest the middle of the shape, where it can be seen.
        let middle = inverse.apply(bounds.center)
        let step = fill.step(for: tile.size)
        let row = Int(max(-1e6, min(1e6, (middle.y / step.y).rounded(.down))))
        let shift = (fill.layout == .brick || fill.layout == .hex) && row & 1 == 1 ? step.x / 2 : 0
        let column = Int(max(-1e6, min(1e6, ((middle.x - shift) / step.x).rounded(.down))))
        return KeyTile(element: element.id, fill: fill, size: tile.size, placement: placement, column: column, row: row,
                       origin: Vec2(Double(column) * step.x + shift, Double(row) * step.y))
    }

    func tileHandles(_ key: KeyTile) -> [(handle: TileHandle, point: Vec2)] {
        let size = key.size
        func at(_ x: Double, _ y: Double) -> Vec2 { key.placement.apply(key.origin + Vec2(x, y)) }
        // Grips of a small tile move outwards, so that they do not pile up on
        // the one in the middle.
        func spread(_ point: Vec2, _ least: Double) -> Vec2 {
            let arm = point - key.center
            guard arm.length > 0, arm.length < least / viewScale else { return point }
            return key.center + arm.normalized * (least / viewScale)
        }
        let corners = key.corners
        let top = Vec2.midpoint(corners[0], corners[1])
        let up = (top - key.center).normalized
        let grip = Self.nodeTolerance
        // Each gap handle sits where the neighbouring tile begins, pushed out
        // far enough not to cover the corner.
        // A small tile has no room for gap grips; the bar sets the gap then.
        let roomy = min((corners[1] - corners[0]).length, (corners[3] - corners[0]).length) * viewScale >= grip * 2
        let grips: [(handle: TileHandle, point: Vec2)] = [
            (.scale, spread(corners[2], grip * 2)),
            (.rotate, spread(top, grip) + up * (Self.knobDistance / viewScale)),
            (.gapX, spread(at(size.width + key.fill.gap.x, size.height / 2), grip * 1.5)),
            (.gapY, spread(at(size.width / 2, size.height + key.fill.gap.y), grip * 1.5)),
            (.offset, key.center),
        ]
        return roomy ? grips : grips.filter { $0.handle != .gapX && $0.handle != .gapY }
    }

    func pickTileHandle(at point: Vec2, of element: Element) -> TileHandle? {
        guard let key = keyTile(of: element) else { return nil }
        let reach = Self.nodeTolerance / 2 / viewScale
        let hit = tileHandles(key)
            .map { (handle: $0.handle, distance: $0.point.distance(to: point)) }
            .filter { $0.distance <= reach }
            .min { $0.distance < $1.distance }?.handle
        if let hit { return hit }
        // Inside a small key tile is also offset; a large one would leave no
        // room to move the shape itself.
        let corners = key.corners
        let tile = PathData(points: corners, closed: true)
        if tile.contains(point), let shape = geometry.bounds(of: element), let box = Rect.bounding(corners),
           box.width * box.height < shape.width * shape.height * 0.35 {
            return .offset
        }
        return nil
    }

    /// The element with its pattern moved by a drag of `handle`.
    func dragTile(_ handle: TileHandle, of element: Element, from start: Vec2, to point: Vec2,
                  constrain: Bool) -> Element {
        if handle == .brush { return dragBrush(element, to: point) }
        guard let key = keyTile(of: element), var style = element.style,
              let inverse = key.placement.inverted() else { return element }
        var fill = key.fill
        var placement = key.placement
        let center = key.center
        switch handle {
        case .brush: break
        case .offset:
            var delta = point - start
            if constrain { delta = delta.constrainedTo45Degrees }
            placement = placement.concatenating(.translation(delta))
        case .scale:
            let from = start - center
            guard from.lengthSquared > 0 else { return element }
            let factor = max(0.05, min(50, (point - center).dot(from) / from.lengthSquared))
            placement = placement.concatenating(.scale(factor, factor, around: center))
        case .rotate:
            var angle = (point - center).angle - (start - center).angle
            let step = Double.pi / 12
            if constrain { angle = (angle / step).rounded() * step }
            placement = placement.concatenating(.rotation(angle, around: center))
        case .gapX, .gapY:
            let moved = inverse.apply(point) - inverse.apply(start)
            let before = fill.step(for: key.size)
            if handle == .gapX {
                fill.gap.x = max(4 - key.size.width, fill.gap.x + moved.x)
                if constrain { fill.gap.y = max(4 - key.size.height, fill.gap.x) }
            } else {
                fill.gap.y = max(4 - key.size.height, fill.gap.y + moved.y)
                if constrain { fill.gap.x = max(4 - key.size.width, fill.gap.y) }
            }
            // The key tile stays put while the others move apart around it.
            let after = fill.step(for: key.size)
            let shifted = (fill.layout == .brick || fill.layout == .hex) && key.row & 1 == 1
            let origin = Vec2(Double(key.column) * after.x + (shifted ? after.x / 2 : 0), Double(key.row) * after.y)
            let beforeOrigin = Vec2(Double(key.column) * before.x + (shifted ? before.x / 2 : 0),
                                    Double(key.row) * before.y)
            placement = Transform.translation(beforeOrigin - origin).concatenating(placement)
        }
        style.fill = .pattern(fill)
        style.fillTransform = FillTransform(start: .zero, end: .zero, transform: placement)
        var result = element
        result.style = style
        return result
    }

    // MARK: Tiles along a path

    /// The one selected shape with tiles along its line.
    private var brushedElement: (element: Element, brush: PathBrush, stroke: BrushedStroke)? {
        let selection = displayedSelection
        guard tileEdit == nil, selection.count == 1, let id = selection.elements.first,
              let element = preview.replacements.values.lazy.compactMap({ $0.find(id) }).first ?? drawing.find(id),
              element.effects == nil, let brush = element.style?.visibleStroke?.brush,
              let stroke = geometry.brushed(element) else { return nil }
        return (element, brush, stroke)
    }

    /// How many tiles the selected line shows and how many it would without a limit.
    public var brushCount: (shown: Int, total: Int)? { brushedElement.map { ($0.stroke.shown, $0.stroke.total) } }

    /// Other tools have settings of their own to show.
    public var showsBrushOptions: Bool { tool.isSelection && brushedElement != nil }

    /// The middle of one tile, by which all of them can be moved along. It is some way
    /// into the path, clear of the grips around the shape.
    func brushGrip() -> (element: ElementID, point: Vec2)? {
        guard tool.isSelection, actionBar != nil, let (element, brush, stroke) = brushedElement, let path = element.contours.first,
              case let measure = PathMeasure(path), measure.length > 0 else { return nil }
        var distance = stroke.distance(ofTile: Double(stroke.first / 3) + 0.5 + brush.offset)
        if distance > measure.length { distance -= measure.length }
        return measure.place(at: distance / measure.length).map { (element.id, $0.point) }
    }

    private func dragBrush(_ element: Element, to point: Vec2) -> Element {
        guard let stroke = geometry.brushed(element), var brush = element.style?.stroke?.brush,
              let path = element.contours.first, let near = path.nearest(to: point) else { return element }
        let measure = PathMeasure(path)
        let distance = measure.share(segment: near.segment, t: near.t) * measure.length
        guard let tile = stroke.tile(at: distance) else { return element }
        let offset = tile - 0.5
        brush.offset = offset - offset.rounded(.down)
        var result = element
        result.style?.stroke?.brush = brush
        return result
    }

    /// Changes the tiles along the selected lines.
    public func setBrush(_ change: (inout PathBrush) -> Void) {
        guard var brush = brushedElement?.brush ?? defaults.stroke.brush else { return }
        change(&brush)
        apply(.strokeBrush(brush))
    }

    // MARK: Numeric settings

    /// Size of the selected shape's tiles, 1 being as drawn.
    public var patternScale: Double {
        guard let t = keyTile?.placement else { return 1 }
        return hypot(t.a, t.b)
    }

    /// Radians.
    public var patternAngle: Double {
        guard let t = keyTile?.placement else { return 0 }
        return atan2(t.b, t.a)
    }

    public func setPattern(scale: Double? = nil, angle: Double? = nil, _ change: ((inout PatternFill) -> Void)? = nil) {
        guard let key = keyTile, var style = drawing.find(key.element)?.style else { return }
        var placement = key.placement
        if let scale {
            let current = hypot(placement.a, placement.b)
            if current > 0 {
                let factor = max(0.01, scale) / current
                placement = placement.concatenating(.scale(factor, factor, around: key.center))
            }
        }
        if let angle {
            let delta = angle - atan2(placement.b, placement.a)
            placement = placement.concatenating(.rotation(delta, around: key.center))
        }
        var fill = key.fill
        change?(&fill)
        style.fill = .pattern(fill)
        style.fillTransform = FillTransform(start: .zero, end: .zero, transform: placement)
        defaults.fill = .pattern(fill)
        edit("Change Pattern") {
            drawing.modify(key.element) { $0.style = style }
        }
    }

    // MARK: Expanding

    /// The most tiles one shape is written out as.
    private static var maximumExpandedTiles: Int { 2000 }

    /// A path with its patterned fill and brush written out, or nothing when it has neither.
    func expandedPatterns(_ element: Element) -> Element? {
        let filled = expandedPattern(element)
        let base = filled ?? element
        guard let tiles = geometry.brushed(base) else { return filled }
        return ElementGeometry.replacingStroke(of: base, with: tiles.elements)
    }

    /// A patterned path as a mask over real copies of its tile, or nothing for
    /// other objects and patterns too fine to write out.
    func expandedPattern(_ element: Element) -> Element? {
        switch element.content {
        case .path, .compoundPath: break
        default: return nil
        }
        guard var style = element.style, case .pattern(let fill) = style.fill, style.masked == nil,
              let tile = drawing.patterns[fill.pattern] ?? PatternTile.preset(fill.pattern),
              let placement = keyTile(of: element)?.placement, let inverse = placement.inverted(),
              let bounds = geometry.bounds(of: element) else { return nil }
        let area = inverse.apply(bounds)
        let range = fill.cells(covering: area, size: tile.size)
        guard range.columns.count <= Self.maximumExpandedTiles, range.rows.count <= Self.maximumExpandedTiles,
              range.columns.count * range.rows.count <= Self.maximumExpandedTiles else { return nil }
        var copies: [Element] = []
        for row in range.rows {
            for column in range.columns {
                let cell = fill.cell(column: column, row: row, size: tile.size).concatenating(placement)
                guard cell.apply(Rect(origin: .zero, size: tile.size)).intersects(bounds) else { continue }
                copies += tile.elements.map { $0.transformed(cell) }
            }
        }
        style.fill = nil
        style.fillTransform = nil
        style.masked = copies
        var result = element
        result.style = style
        return result
    }

    // MARK: Editing the tile

    /// Opens the tile of the selected shape.
    public func editTile() {
        if let key = keyTile { editPattern(key.fill.pattern) }
    }

    /// Opens a pattern's artwork alone, on a page the size of one tile. The
    /// drawing is out of sight until `finishTileEdit`.
    public func editPattern(_ id: PatternID) {
        guard tileEdit == nil, let tile = drawing.patterns[id] ?? PatternTile.preset(id) else { return }
        endTextEditing()
        finishSourceEdit()
        tool = .select
        finishPenPath()
        cancelGesture()
        focus = nil
        guideLayout = nil
        let layerID = drawing.makeLayerID()
        var layer = InkLayer(id: layerID, name: tile.name, highlightColor: Drawing.highlightColor(at: 0))
        layer.editsPattern = id
        layer.elements = tile.elements.map { drawing.assigningNewIDs(to: $0) }
        tileEdit = TileEdit(pattern: id, layer: layerID, name: tile.name, size: tile.size,
                            previousLayer: drawing.activeLayerID, previousSelection: selection.elements,
                            opened: layer.elements, original: drawing.patterns[id])
        // A tile cannot be filled with itself.
        if defaults.fill?.pattern?.pattern == id {
            let standIn = Fill.color(tile.colors.first ?? InkColor(white: 0.15))
            tileEdit?.fill = (defaults.fill, standIn)
            defaults.fill = standIn
        }
        drawing.layers.append(layer)
        drawing.activeLayerID = layerID
        selection.clear()
        publishTileChange()
    }

    public func finishTileEdit() {
        guard let edit = tileEdit else { return }
        endTextEditing()
        finishSourceEdit()
        tool = .select
        finishPenPath()
        cancelGesture()
        focus = nil
        syncTile()
        restoreFill(after: edit)
        tileEdit = nil
        drawing.layers.removeAll { $0.id == edit.layer }
        drawing.activeLayerID = drawing.layerIndex(edit.previousLayer) != nil
            ? edit.previousLayer : drawing.layers[drawing.layers.count - 1].id
        selection.clear()
        selection.elements = edit.previousSelection
        sanitizeSelection()
        publishTileChange()
    }

    private func restoreFill(after edit: TileEdit) {
        if let fill = edit.fill, defaults.fill == fill.standIn { defaults.fill = fill.saved }
    }

    private func publishTileChange() {
        var change = ChangeSet()
        change.redrawAll = true
        change.documentChanged = true
        change.selectionChanged = true
        change.layersChanged = true
        change.settingsChanged = true
        change.toolStateChanged = true
        notify(change)
    }

    /// Writes what is on the editing layer back into the tile.
    func syncTile() {
        guard let edit = tileEdit, let index = drawing.layerIndex(edit.layer),
              var tile = drawing.patterns[edit.pattern] ?? PatternTile.preset(edit.pattern) else { return }
        let drawn = drawing.layers[index].elements
        // Looking at a tile changes nothing, not even its identifiers.
        if drawn == edit.opened {
            drawing.patterns[edit.pattern] = edit.original
            return
        }
        let elements = drawn.map { withoutCycles($0, tile: edit.pattern) }
        // An emptied tile keeps its old artwork, so shapes never go blank.
        guard !elements.isEmpty, elements != tile.elements else { return }
        tile.elements = elements
        drawing.patterns[edit.pattern] = tile
    }

    /// Turns a fill that would make the tile contain itself grey.
    private func withoutCycles(_ element: Element, tile: PatternID) -> Element {
        func reaches(_ id: PatternID, _ seen: inout Set<PatternID>) -> Bool {
            if id == tile { return true }
            guard seen.insert(id).inserted, let used = drawing.patterns[id] else { return false }
            return patterns(usedBy: used.elements)[tile] != nil
        }
        var result = element
        if var style = result.style {
            var seen: Set<PatternID> = []
            if let id = style.fill?.pattern?.pattern, reaches(id, &seen) {
                style.fill = .color(InkColor(white: 0.7))
                style.fillTransform = nil
            }
            seen = []
            if let id = style.stroke?.brush?.pattern, reaches(id, &seen) { style.stroke?.brush = nil }
            style.masked = style.masked?.map { withoutCycles($0, tile: tile) }
            result.style = style
        }
        if let children = result.children { result.setChildren(children.map { withoutCycles($0, tile: tile) }) }
        return result
    }

    /// After undo or redo, the editing layer only exists while editing.
    func sanitizeTileState() {
        if let edit = tileEdit, drawing.layerIndex(edit.layer) == nil {
            restoreFill(after: edit)
            tileEdit = nil
        }
        guard tileEdit == nil, drawing.layers.contains(where: { $0.editsPattern != nil }) else { return }
        drawing.layers.removeAll { $0.editsPattern != nil }
        if drawing.layerIndex(drawing.activeLayerID) == nil, let last = drawing.layers.last {
            drawing.activeLayerID = last.id
        }
    }
}
