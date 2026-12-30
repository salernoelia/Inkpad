import Foundation
import InkGeometry

/// A platform-neutral description of what to paint. Renderers execute the
/// operations in order; the core never draws.
public enum DrawOp: Sendable, Hashable {
    case fill([PathData], Fill, FillTransform?, FillRule)
    /// The stroke outline and arrowheads are painted as one shape.
    case stroke([PathData], arrows: [PathData], LineStyle)
    case image(ImageID, Transform)
    /// `tile` repeated inside the shape; the transform maps pattern space into
    /// the document.
    case pattern([PathData], PatternFill, tile: DisplayList, size: Size2, Transform, FillRule)
    case pushClip([PathData], FillRule)
    case popClip
    /// `isolated` composites the group as a unit before applying its effects.
    case pushGroup(opacity: Double, blend: InkBlendMode, shadow: DropShadow?, isolated: Bool)
    case popGroup
    /// Hairline outline, used by outline mode.
    case outline([PathData], fillGlyphs: [PathData])
}

public struct DisplayList: Sendable, Hashable {
    public var ops: [DrawOp]

    public init(ops: [DrawOp] = []) { self.ops = ops }
}

/// Turns model elements into drawing operations.
public struct DisplayListBuilder: Sendable {
    public var geometry: ElementGeometry
    public var outlineMode: Bool
    /// The part of the document being painted, with room for antialiasing.
    /// When set, parts of a group that certainly cannot reach it are left out;
    /// the objects themselves are for the caller to choose. Contours of one
    /// shape are never left out: the whole built path is kept between tiles,
    /// which beats building a smaller one for each.
    public var visible: Rect?

    public init(geometry: ElementGeometry, outlineMode: Bool = false) {
        self.geometry = geometry
        self.outlineMode = outlineMode
    }

    /// The whole drawing. Elements that cannot touch `clip` are skipped.
    public func build(_ drawing: Drawing, clip: Rect? = nil, excluding excluded: Set<ElementID> = []) -> DisplayList {
        var list = DisplayList()
        for layer in drawing.layers where layer.visible {
            let elements = layer.elements.filter { element in
                guard !excluded.contains(element.id) else { return false }
                guard let clip else { return true }
                return geometry.styleBounds(of: element)?.intersects(clip) ?? false
            }
            append(layer: layer, elements: elements, to: &list)
        }
        return list
    }

    public func append(layer: InkLayer, elements: [Element], to list: inout DisplayList) {
        guard !elements.isEmpty else { return }
        let grouped = !outlineMode && (layer.opacity != 1 || layer.blendMode != .normal)
        if grouped {
            list.ops.append(.pushGroup(opacity: layer.opacity, blend: layer.blendMode, shadow: nil, isolated: true))
        }
        for element in elements { append(element, to: &list) }
        if grouped { list.ops.append(.popGroup) }
    }

    public func build(_ elements: [Element]) -> DisplayList {
        var list = DisplayList()
        for element in elements { append(element, to: &list) }
        return list
    }

    public func append(_ element: Element, to list: inout DisplayList) {
        if element.effects != nil {
            unculled.append(geometry.resolved(element), to: &list)
            return
        }
        // A shadow can be cast into view by what is itself out of view.
        if element.shadow != nil, visible != nil {
            unculled.append(element, to: &list)
            return
        }
        if outlineMode {
            appendOutline(element, to: &list)
            return
        }

        let brushed = geometry.brushed(element)

        // A single paint operation can take alpha, blend and shadow directly;
        // anything that paints more than once needs to composite as a unit.
        let needsState = element.opacity != 1 || element.shadow != nil || element.blendMode != .normal
        let isolated: Bool
        switch element.content {
        case .path(_, let style), .compoundPath(_, let style), .text(_, let style), .textOnPath(_, _, let style):
            guard style.paintsAnything else { return }
            isolated = style.masked != nil || (style.fill != nil && style.visibleStroke != nil)
                || (style.fill?.gradient != nil && element.shadow != nil)
                || ((style.fill?.pattern != nil || brushed != nil) && needsState)
        case .image:
            isolated = false
        case .group, .replica:
            isolated = needsState
        }

        if needsState {
            list.ops.append(.pushGroup(opacity: element.opacity, blend: element.blendMode, shadow: element.shadow, isolated: isolated))
        }

        switch element.content {
        case .path(let path, let style):
            appendShape(fill: [path], stroke: [path], clip: [path], style: style, brushed: brushed, to: &list)
        case .compoundPath(let paths, let style):
            appendShape(fill: paths, stroke: paths, clip: paths, style: style, brushed: brushed, to: &list)
        case .text(let box, let style):
            let contours = geometry.textEngine.layout(box).contours
            appendShape(fill: contours, stroke: contours, clip: contours, style: style, glyphs: true, to: &list)
        case .textOnPath(let path, let run, let style):
            let contours = geometry.textEngine.layout(run, along: path).contours
            appendShape(fill: contours, stroke: contours, clip: contours, style: style, glyphs: true, to: &list)
        case .image(let id, let transform):
            list.ops.append(.image(id, transform))
        case .group(let children):
            for child in children where mayShow(child) { append(child, to: &list) }
        case .replica:
            let builder = unculled
            for copy in geometry.copies(of: element) { builder.append(copy, to: &list) }
        }

        if needsState { list.ops.append(.popGroup) }
    }

    private func appendShape(fill: [PathData], stroke: [PathData], clip: [PathData], style: Style,
                             glyphs: Bool = false, brushed: BrushedStroke? = nil, to list: inout DisplayList) {
        // Glyph outlines are always filled with the non-zero rule.
        let rule = glyphs ? FillRule.nonZero : style.fillRule
        if let paint = style.fill, !fill.isEmpty {
            if case .pattern(let use) = paint {
                appendPattern(use, in: fill, placement: style.fillTransform, rule: rule, to: &list)
            } else {
                list.ops.append(.fill(fill, paint, style.fillTransform, rule))
            }
        }
        if let masked = style.masked, !clip.isEmpty {
            list.ops.append(.pushClip(clip, glyphs ? .nonZero : .nonZero))
            let builder = unculled
            for element in masked { builder.append(element, to: &list) }
            list.ops.append(.popClip)
        }
        if let line = style.visibleStroke, !stroke.isEmpty {
            if let brushed, let brush = line.brush {
                // Tiles never use the pattern they belong to.
                var inner = unculled
                inner.geometry.patterns[brush.pattern] = nil
                for tile in brushed.elements { inner.append(tile, to: &list) }
            } else if line.profile != nil, !glyphs {
                let pieces = StrokeCache.shared.pieces(of: stroke, line, tolerance: geometry.tolerance)
                if !pieces.isEmpty { list.ops.append(.fill(pieces, .color(line.color), nil, .nonZero)) }
            } else if line.hasArrow, !glyphs {
                var shortened: [PathData] = []
                var arrows: [PathData] = []
                for path in stroke {
                    let result = path.arrowedStroke(line)
                    shortened.append(result.path)
                    arrows += result.arrows
                }
                list.ops.append(.stroke(shortened, arrows: arrows, line))
            } else {
                list.ops.append(.stroke(stroke, arrows: [], line))
            }
        }
    }

    private func appendPattern(_ use: PatternFill, in paths: [PathData], placement: FillTransform?, rule: FillRule,
                               to list: inout DisplayList) {
        // A shape whose tile has gone missing paints nothing.
        guard let tile = geometry.patterns[use.pattern], !tile.elements.isEmpty else { return }
        // Leaving the pattern out while its own tile is built stops a tile that
        // is filled with itself from recurring.
        // The tile has coordinates of its own, so nothing is culled in it.
        var inner = unculled
        inner.geometry.patterns[use.pattern] = nil
        let origin = Rect.union(paths.map(\.bounds))?.origin ?? .zero
        list.ops.append(.pattern(paths, use, tile: inner.build(tile.elements), size: tile.size,
                                 placement?.transform ?? .translation(origin), rule))
    }

    private var unculled: DisplayListBuilder {
        var result = self
        result.visible = nil
        return result
    }

    /// How far from its outline a plain stroke can paint: the tip of the longest
    /// miter, or the corner of a square cap.
    private static func reach(of line: LineStyle) -> Double {
        line.width / 2 * max(LineStyle.miterLimit, 2.0.squareRoot())
    }

    private func mayShow(_ element: Element) -> Bool {
        guard let visible, let area = paintBounds(element) else { return true }
        return area.intersects(visible)
    }

    /// A box nothing of the element is painted outside of. Nil when that is not
    /// simple to tell, which keeps the element.
    private func paintBounds(_ element: Element) -> Rect? {
        guard element.effects == nil, element.shadow == nil else { return nil }
        switch element.content {
        case .path(let path, let style):
            return paintBounds([path], style)
        case .compoundPath(let paths, let style):
            return paintBounds(paths, style)
        case .image:
            return geometry.bounds(of: element)
        case .group(let children):
            var result: Rect?
            for child in children {
                guard let area = paintBounds(child) else { return nil }
                result = Rect.union(result, area)
            }
            return result
        case .text, .textOnPath, .replica:
            return nil
        }
    }

    private func paintBounds(_ paths: [PathData], _ style: Style) -> Rect? {
        let line = style.visibleStroke
        guard style.masked == nil, line?.brush == nil, line?.profile == nil, line?.hasArrow != true,
              let bounds = Rect.union(paths.lazy.map(\.bounds)) else { return nil }
        return line.map { bounds.expanded(by: Self.reach(of: $0)) } ?? bounds
    }

    private func appendOutline(_ element: Element, to list: inout DisplayList) {
        if element.effects != nil {
            appendOutline(geometry.resolved(element), to: &list)
            return
        }
        switch element.content {
        case .path(let p, _):
            list.ops.append(.outline([p], fillGlyphs: []))
        case .compoundPath(let p, _):
            list.ops.append(.outline(p, fillGlyphs: []))
        case .text(let box, _):
            let frame = geometry.frameCorners(of: element).map { PathData(points: $0, closed: true) }
            list.ops.append(.outline(frame.map { [$0] } ?? [], fillGlyphs: geometry.textEngine.layout(box).contours))
        case .textOnPath(let p, let run, _):
            list.ops.append(.outline([p], fillGlyphs: geometry.textEngine.layout(run, along: p).contours))
        case .image:
            guard let c = geometry.frameCorners(of: element) else { return }
            // An outline with a cross through it.
            list.ops.append(.outline([PathData(points: c, closed: true), .line(from: c[0], to: c[2]), .line(from: c[1], to: c[3])], fillGlyphs: []))
        case .group(let children):
            for child in children { appendOutline(child, to: &list) }
        case .replica:
            for copy in geometry.copies(of: element) { appendOutline(copy, to: &list) }
        }
    }
}
