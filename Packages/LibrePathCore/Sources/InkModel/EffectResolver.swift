import Foundation
import InkGeometry

extension ElementGeometry {
    /// Good for drawing at actual size.
    public static let standardTolerance = 0.25
    /// For output that may be enlarged later.
    public static let fineTolerance = 1.0 / 64

    /// The tolerance for drawing with `scale` pixels per point. Steps of four, so
    /// that zooming seldom recomputes anything. `coarse` is for use during a drag.
    public static func tolerance(forScale scale: Double, coarse: Bool = false) -> Double {
        guard scale > 0, scale.isFinite else { return standardTolerance }
        let step = (log2(standardTolerance / scale) / 2).rounded(.down) + (coarse ? 1 : 0)
        return pow(4, min(4, max(-10, step)))
    }

    /// The element as it is drawn: effects turned into plain geometry. Other
    /// elements come back as they are.
    public func resolved(_ element: Element) -> Element {
        guard element.effects != nil else { return element }
        // Marked tiles are only of use to who asked for them.
        let result = marksTiles ? EffectResolver(geometry: self).resolve(element)
            : effectCache.result(for: element, geometry: self) { EffectResolver(geometry: self).resolve(element) }
        guard element.id == source else { return result }
        var ghost = result
        ghost.opacity *= 0.3
        var plain = element
        plain.effects = nil
        return Element(id: element.id, content: .group([ghost, plain]))
    }

    /// The copies of a replica, whose sources are only distorted once.
    public func copies(of element: Element) -> [Element] {
        guard let sources = element.children, sources.contains(where: { $0.effects != nil }) else {
            return element.copies
        }
        var plain = element
        plain.setChildren(sources.map(resolved))
        return plain.copies
    }

    /// The box effects work on, in the space of the element's effect frame.
    /// Without effects yet, `frame` stands in for theirs.
    public func effectBox(of element: Element, frame: Transform? = nil) -> Rect? {
        var plain = element
        plain.effects = nil
        guard let inverse = (element.effects?.frame ?? frame ?? .identity).inverted() else { return nil }
        let resolver = EffectResolver(geometry: self)
        return resolver.box(of: resolver.lowered(plain), in: inverse)
    }

    /// The middle of the first side of an element and the direction away from
    /// it, in the space of its effect frame.
    public func firstEdge(of element: Element) -> (point: Vec2, normal: Vec2)? {
        var plain = element
        plain.effects = nil
        guard let inverse = (element.effects?.frame ?? .identity).inverted() else { return nil }
        func first(_ element: Element) -> BezierSegment? {
            if let children = element.children { return children.lazy.compactMap(first).first }
            return element.contours.first { $0.segmentCount > 0 }?.segment(0)
        }
        guard let segment = first(EffectResolver(geometry: self).lowered(plain))?.transformed(inverse) else { return nil }
        let tangent = segment.tangent(at: 0.5)
        return (segment.point(at: 0.5), Vec2(tangent.y, -tangent.x))
    }

    /// The corners of the distorted object in the document, square to its frame.
    public func effectCorners(of element: Element) -> [Vec2]? {
        guard let frame = element.effects?.frame, let inverse = frame.inverted() else { return nil }
        return EffectResolver(geometry: self).box(of: resolved(element), in: inverse)?.corners.map(frame.apply)
    }

    /// The point map of the enabled effects, in the document. Nil when there is
    /// none, or when an effect replaces outlines instead of moving points.
    ///
    /// With `first`, only that effect and those after it count, and any that
    /// replace outlines are passed over.
    public func effectField(of element: Element, from first: EffectID? = nil) -> (any PointField)? {
        guard let stack = element.effects, let inverse = stack.frame.inverted(), let box = effectBox(of: element) else {
            return nil
        }
        var fields: [any PointField] = []
        let effects = first.map { id in stack.effects.drop { $0.id != id } } ?? stack.effects[...]
        for effect in effects where effect.enabled && !effect.kind.isIdentity {
            guard case .field(let field) = effect.kind.stage(box: box, engine: areaEngine) else {
                if first != nil { continue }
                return nil
            }
            fields.append(field)
        }
        return fields.isEmpty ? nil : FusedField(fields: fields, frame: stack.frame, inverse: inverse)
    }
}

enum EffectStage {
    case field(any PointField)
    case rewrite(any PathRewriter)
}

extension Effect.Kind {
    /// True when the settings leave everything as it is.
    public var isIdentity: Bool {
        switch self {
        case .warp(let warp): warp.isIdentity
        case .envelope(let mesh): !mesh.isValid || mesh.isIdentity
        case .twirl(let angle): angle == 0
        case .roughen(let size, _, _, _): size == 0
        case .zigzag(let amplitude, _, _): amplitude == 0
        case .puckerBloat(let amount): amount == 0
        case .tweak(let amount, _): amount == .zero
        case .roundCorners(let radius): radius <= 0
        case .offset(let distance, _): distance == 0
        }
    }

    /// Whether the effect moves points, so that anchors still have a place on
    /// the distorted outline.
    public var isField: Bool {
        switch self {
        case .warp, .envelope, .twirl: true
        default: false
        }
    }

    func stage(box: Rect, engine: any PathBooleanEngine) -> EffectStage {
        switch self {
        case .warp(let warp): .field(WarpField(warp, box: box))
        case .envelope(let mesh): .field(EnvelopeField(mesh, box: box))
        case .twirl(let angle): .field(TwirlField(angle: angle, box: box))
        case .roughen(let size, let detail, let smooth, let seed):
            .rewrite(Roughen(size: size, detail: detail, smooth: smooth, seed: seed))
        case .zigzag(let amplitude, let ridges, let smooth):
            .rewrite(Zigzag(amplitude: amplitude, ridges: ridges, smooth: smooth))
        case .puckerBloat(let amount): .rewrite(PuckerBloat(amount: amount))
        case .tweak(let amount, let seed): .rewrite(Tweak(amount: amount, seed: seed))
        case .roundCorners(let radius): .rewrite(RoundCorners(radius: radius))
        case .offset(let distance, let join): .rewrite(Offset(distance: distance, join: join, engine: engine))
        }
    }
}

extension Element {
    func regrouped(_ children: [Element]) -> Element {
        var result = self
        result.content = .group(children)
        return result
    }
}

struct EffectResolver {
    var geometry: ElementGeometry

    /// Most nodes one element may turn into.
    static let nodeLimit = 200_000

    /// What is left to do once neighbouring fields have been fused.
    private enum Pass {
        case field(FusedField, center: Vec2)
        case rewrite(any PathRewriter, box: Rect, frame: Transform, inverse: Transform)
    }

    private struct Run {
        var passes: [Pass]
        var resampler: PathResampler
        var pathCount = 0
    }

    func resolve(_ element: Element) -> Element {
        var plain = element
        plain.effects = nil
        guard let stack = element.effects, let inverse = stack.frame.inverted(),
              stack.effects.contains(where: { $0.enabled && !$0.kind.isIdentity }) else { return plain }
        var source = lowered(plain)
        guard let box = box(of: source, in: inverse) else { return plain }

        var passes: [Pass] = []
        var fields: [any PointField] = []
        func flush() {
            guard !fields.isEmpty else { return }
            passes.append(.field(FusedField(fields: fields, frame: stack.frame, inverse: inverse),
                                 center: stack.frame.apply(box.center)))
            fields = []
        }
        for effect in stack.effects where effect.enabled && !effect.kind.isIdentity {
            switch effect.kind.stage(box: box, engine: geometry.areaEngine) {
            case .field(let field): fields.append(field)
            case .rewrite(let rewriter):
                flush()
                passes.append(.rewrite(rewriter, box: box, frame: stack.frame, inverse: inverse))
            }
        }
        flush()
        if stack.distortStroke { source = outliningStrokes(source) }

        var tolerance = geometry.tolerance
        for _ in 0..<5 {
            var run = Run(passes: passes, resampler: PathResampler(tolerance: tolerance, budget: Self.nodeLimit))
            let result = apply(&run, to: source, rewriting: true)
            if !run.resampler.isExhausted { return result }
            tolerance *= 4
        }
        var run = Run(passes: passes, resampler: PathResampler(tolerance: tolerance, maximumDepth: 0))
        return apply(&run, to: source, rewriting: true)
    }

    // MARK: Lowering

    /// Reduces an element to paths, images and groups of them.
    func lowered(_ element: Element) -> Element {
        if element.effects != nil { return lowered(geometry.resolved(element)) }
        // Groups nest deeply, so the way down is kept free of large frames.
        if case .group(let children) = element.content { return element.regrouped(children.map(lowered)) }
        return loweredLeaf(element)
    }

    private func loweredLeaf(_ element: Element) -> Element {
        var result = element
        switch element.content {
        case .path, .compoundPath, .image, .group:
            break
        case .text(let box, let style):
            result.content = .compoundPath(geometry.textEngine.layout(box).contours, glyphStyle(style))
        case .textOnPath(let path, let run, let style):
            result.content = .compoundPath(geometry.textEngine.layout(run, along: path).contours, glyphStyle(style))
        case .replica(let replicator, let children):
            let sources = children.map(lowered)
            result.content = .group(replicator.transforms.reversed().flatMap { t in sources.map { $0.transformed(t) } })
        }
        if var style = result.style, let masked = style.masked {
            style.masked = masked.map(lowered)
            result.style = style
        }
        return result
    }

    private func glyphStyle(_ style: Style) -> Style {
        var result = style
        result.fillRule = .nonZero
        result.stroke = style.stroke?.plain
        return result
    }

    /// Bounds in the space `inverse` leads to.
    func box(of element: Element, in inverse: Transform) -> Rect? {
        switch element.content {
        case .path, .compoundPath:
            return Rect.union(element.contours.map { inverse.isIdentity ? $0.bounds : $0.transformed(inverse).bounds })
        case .image:
            return geometry.frameCorners(of: element).flatMap { Rect.bounding($0.map(inverse.apply)) }
        case .group(let children):
            return Rect.union(children.map { box(of: $0, in: inverse) })
        case .text, .textOnPath, .replica:
            return box(of: lowered(element), in: inverse)
        }
    }

    /// Turns strokes into filled shapes, so that they are distorted as well.
    func outliningStrokes(_ element: Element) -> Element {
        var result = element
        if let children = element.children {
            result.setChildren(children.map(outliningStrokes))
            return result
        }
        if let (expanded, inner) = geometry.expandedBrush(element) {
            return EffectResolver(geometry: inner).outliningStrokes(expanded)
        }
        guard var style = element.style else { return element }
        style.masked = style.masked?.map(outliningStrokes)
        result.style = style
        guard let line = style.visibleStroke else { return result }
        let outline = geometry.areaEngine.strokeArea(element.contours, line, tolerance: geometry.tolerance)
        guard !outline.isEmpty else { return result }
        let stroke = Element.Content.compoundPath(outline, Style(fill: .color(line.color), fillRule: .evenOdd))
        style.stroke = nil
        guard style.paintsAnything else {
            result.content = stroke
            return result
        }
        result.style = style
        result.content = .group([Element(id: element.id, content: result.content), Element(id: element.id, content: stroke)])
        return result
    }

    // MARK: Applying

    private func apply(_ run: inout Run, to element: Element, rewriting: Bool) -> Element {
        if case .group(let children) = element.content {
            return element.regrouped(children.map { apply(&run, to: $0, rewriting: rewriting) })
        }
        return applyToLeaf(&run, element, rewriting: rewriting)
    }

    private func applyToLeaf(_ run: inout Run, _ element: Element, rewriting: Bool) -> Element {
        var result = element
        switch element.content {
        case .path(_, let style), .compoundPath(_, let style):
            var contours = element.contours
            var style = style
            let first = run.pathCount
            if rewriting, run.passes.contains(where: { if case .field = $0 { true } else { false } }),
               let cells = cells(of: style, in: contours) {
                // The tiles bend too, so they are laid out one by one and
                // clipped to the shape.
                if style.fillRule == .evenOdd, contours.count > 1 {
                    // Clips do not know this rule; the same area without it.
                    let area = geometry.areaEngine.combine([(contours, .evenOdd)], .union)
                    if !area.isEmpty { contours = area }
                    style.fillRule = .nonZero
                }
                style.fill = nil
                style.fillTransform = nil
                style.masked = cells + (style.masked ?? [])
            }
            run.pathCount += contours.count
            for pass in run.passes {
                switch pass {
                case .field(let field, let center):
                    contours = contours.map { run.resampler.deform($0, by: field) }
                    // A gradient or pattern follows as well as an affine map can.
                    if let placement = style.fillTransform, let affine = field.affine(at: center) {
                        style.fillTransform = placement.applying(affine)
                    }
                case .rewrite(let rewriter, let box, let frame, let inverse):
                    guard rewriting else { continue }
                    contours = rewriter.rewrite(contours.map { $0.transformed(inverse) }, in: box, first: first,
                                                rule: style.fillRule).map { $0.transformed(frame) }
                    if rewriter is Offset { style.fillRule = .evenOdd }
                }
            }
            // What is inside a mask bends with it, but keeps its own outlines.
            style.masked = style.masked?.map { apply(&run, to: $0, rewriting: false) }
            if case .path = element.content, contours.count == 1 {
                result.content = .path(contours[0], style)
            } else {
                result.content = .compoundPath(contours, style)
            }
        case .image:
            for pass in run.passes {
                if case .field(let field, _) = pass { result = bent(result, by: field, tolerance: run.resampler.tolerance) }
            }
        case .text, .textOnPath, .group, .replica:
            break
        }
        return result
    }

    // MARK: Patterns

    /// Most tiles laid out one by one; finer patterns keep their plain look.
    private static let cellLimit = 600

    private func cells(of style: Style, in contours: [PathData]) -> [Element]? {
        guard case .pattern(let use) = style.fill, let tile = geometry.patterns[use.pattern], !tile.elements.isEmpty,
              let bounds = Rect.union(contours.map(\.bounds)) else { return nil }
        let placement = style.fillTransform?.transform ?? .translation(bounds.origin)
        guard let inverse = placement.inverted() else { return nil }
        let area = inverse.apply(bounds)
        let range = use.cells(covering: area, size: tile.size)
        guard range.columns.count * range.rows.count <= Self.cellLimit else { return nil }
        // Without itself, so that a tile filled with itself comes to an end.
        var inner = self
        inner.geometry.patterns[use.pattern] = nil
        let stamp = TileStamp(tile, placement: placement, geometry: inner.geometry)
        var result: [Element] = []
        for row in range.rows {
            for column in range.columns {
                let cell = use.cell(column: column, row: row, size: tile.size)
                guard cell.apply(Rect(origin: .zero, size: tile.size)).intersects(area) else { continue }
                result += stamp.placed(cell.concatenating(placement))
            }
        }
        if geometry.marksTiles { for i in result.indices { result[i].id = PatternWriter.tileID } }
        return result
    }

    // MARK: Images

    /// A picture cut into triangles that are each placed on their own, or just
    /// moved when the field treats all of it alike.
    private func bent(_ element: Element, by field: FusedField, tolerance: Double) -> Element {
        if let children = element.children {
            // Already cut up by an earlier pass: move the pieces.
            var result = element
            result.setChildren(children.map { piece in
                guard case .path(let clip, var style) = piece.content, let center = clip.bounds?.center,
                      let affine = field.affine(at: center) else { return piece }
                style.masked = style.masked?.map { $0.transformed(affine) }
                return Element(id: piece.id, content: .path(clip.transformed(affine), style))
            })
            return result
        }
        guard case .image(let id, let placement) = element.content, let asset = geometry.images[id] else { return element }
        let size = asset.pixelSize
        func source(_ x: Double, _ y: Double) -> Vec2 { Vec2(x * size.width, y * size.height) }
        func target(_ p: Vec2) -> Vec2 { field.map(placement.apply(p)) }

        /// Largest error of drawing every triangle of an n × n grid straight.
        func error(_ n: Int) -> Double {
            var worst = 0.0
            for row in 0..<n {
                for column in 0..<n {
                    let a = source(Double(column) / Double(n), Double(row) / Double(n))
                    let b = source(Double(column + 1) / Double(n), Double(row + 1) / Double(n))
                    let middle = target(Vec2.midpoint(a, b))
                    worst = max(worst, middle.distance(to: .midpoint(target(a), target(b))))
                    worst = max(worst, middle.distance(to: .midpoint(target(Vec2(b.x, a.y)), target(Vec2(a.x, b.y)))))
                }
            }
            return worst
        }
        // Straight pieces are less exact than curves; half a point is plenty.
        let allowed = max(tolerance, 0.5)
        var n = 1
        while n < 16, error(n) > allowed || (n < 4 && error(n * 3) > allowed) { n *= 2 }

        func triangle(_ s: (Vec2, Vec2, Vec2)) -> Element? {
            let d = (target(s.0), target(s.1), target(s.2))
            let from = Transform(a: s.1.x - s.0.x, b: s.1.y - s.0.y, c: s.2.x - s.0.x, d: s.2.y - s.0.y, tx: s.0.x, ty: s.0.y)
            let to = Transform(a: d.1.x - d.0.x, b: d.1.y - d.0.y, c: d.2.x - d.0.x, d: d.2.y - d.0.y, tx: d.0.x, ty: d.0.y)
            guard abs(to.determinant) > 1e-9, let inverse = from.inverted() else { return nil }
            let affine = inverse.concatenating(to)
            // A little overlap hides the seams.
            let center = (d.0 + d.1 + d.2) / 3
            let clip = PathData(points: [d.0, d.1, d.2].map { $0 + ($0 - center).normalized * (tolerance * 2) }, closed: true)
            return Element(id: element.id, content: .path(clip, Style(masked: [
                Element(id: element.id, content: .image(id, affine)),
            ])))
        }
        var pieces: [Element] = []
        for row in 0..<n {
            for column in 0..<n {
                let x0 = Double(column) / Double(n), x1 = Double(column + 1) / Double(n)
                let y0 = Double(row) / Double(n), y1 = Double(row + 1) / Double(n)
                let corners = (source(x0, y0), source(x1, y0), source(x1, y1), source(x0, y1))
                if let piece = triangle((corners.0, corners.1, corners.2)) { pieces.append(piece) }
                if let piece = triangle((corners.0, corners.2, corners.3)) { pieces.append(piece) }
            }
        }
        var result = element
        result.content = .group(pieces)
        return result
    }
}
