import Foundation
import InkGeometry

/// Computes derived geometry. Nothing here is stored in the model.
public struct ElementGeometry: Sendable {
    public var images: [ImageID: ImageAsset]
    public var textEngine: any TextLayoutEngine
    public var patterns: [PatternID: PatternTile] = [:]
    /// Needed by the effects that work on areas, such as offsetting.
    public var areaEngine: any PathBooleanEngine
    /// How far a distorted outline may be from the exact one.
    public var tolerance = Self.standardTolerance
    public var effectCache = EffectCache.shared
    /// An element whose own outlines are being edited. It shows as it is, over a
    /// faint picture of what its effects make of it.
    public var source: ElementID?
    /// Tiles that effects bend are given `PatternWriter.tileID`.
    var marksTiles = false

    public init(images: [ImageID: ImageAsset], textEngine: any TextLayoutEngine,
                areaEngine: any PathBooleanEngine = UnavailablePathBooleanEngine()) {
        self.images = images
        self.textEngine = textEngine
        self.areaEngine = areaEngine
    }

    public init(drawing: Drawing, textEngine: any TextLayoutEngine,
                areaEngine: any PathBooleanEngine = UnavailablePathBooleanEngine()) {
        self.init(images: drawing.images, textEngine: textEngine, areaEngine: areaEngine)
        patterns = drawing.patterns
    }

    /// The four corners of a text box or image in document space.
    public func frameCorners(of element: Element) -> [Vec2]? {
        if element.effects != nil { return effectCorners(of: element) }
        switch element.content {
        case .text(let box, _):
            let size = textEngine.layout(box).naturalSize
            return Rect(origin: .zero, size: size).corners.map(box.transform.apply)
        case .image(let id, let transform):
            guard let asset = images[id] else { return nil }
            return asset.naturalBounds.corners.map(transform.apply)
        default:
            return nil
        }
    }

    /// Geometric bounds, ignoring strokes and effects.
    public func bounds(of element: Element) -> Rect? {
        if element.effects != nil { return bounds(of: resolved(element)) }
        return switch element.content {
        case .path(let p, _), .textOnPath(let p, _, _):
            p.bounds
        case .compoundPath(let paths, _):
            Rect.union(paths.lazy.map(\.bounds))
        case .text, .image:
            frameCorners(of: element).flatMap { Rect.bounding($0) }
        case .group(let children):
            Rect.union(children.lazy.map { bounds(of: $0) })
        case .replica:
            Rect.union(copies(of: element).lazy.map { bounds(of: $0) })
        }
    }

    public func bounds<S: Sequence>(of elements: S) -> Rect? where S.Element == Element {
        Rect.union(elements.lazy.map { bounds(of: $0) })
    }

    /// Everything the element can paint: strokes, arrowheads, glyphs and shadow.
    public func styleBounds(of element: Element) -> Rect? {
        // The outline drawn may be finer than the one measured.
        if element.effects != nil { return styleBounds(of: resolved(element))?.expanded(by: tolerance) }
        var result: Rect?
        switch element.content {
        case .path(let path, let style):
            result = brushed(element).map { Rect.union($0.bounds, path.bounds) } ?? strokeBounds([path], style.visibleStroke)
        case .compoundPath(let paths, let style):
            result = brushed(element).map { paths.reduce($0.bounds) { Rect.union($0, $1.bounds) } }
                ?? strokeBounds(paths, style.visibleStroke)
        case .text(let box, let style):
            let layout = textEngine.layout(box)
            result = Rect.union(layout.glyphBounds.map { glyphOutset($0, style.visibleStroke) }, bounds(of: element))
        case .textOnPath(let path, let run, let style):
            let layout = textEngine.layout(run, along: path)
            result = Rect.union(layout.glyphBounds.map { glyphOutset($0, style.visibleStroke) }, strokeBounds([path], style.visibleStroke))
        case .image:
            result = bounds(of: element)
        case .group(let children):
            result = Rect.union(children.lazy.map { styleBounds(of: $0) })
        case .replica:
            result = Rect.union(copies(of: element).lazy.map { styleBounds(of: $0) })
        }
        if let shadow = element.shadow, let rect = result {
            result = shadow.expanding(rect)
        }
        return result
    }

    private func glyphOutset(_ rect: Rect, _ stroke: LineStyle?) -> Rect {
        guard let stroke else { return rect }
        // Glyph joins can be sharp; allow for long miters.
        return rect.expanded(by: stroke.width * 2)
    }

    private func strokeBounds(_ paths: [PathData], _ stroke: LineStyle?) -> Rect? {
        var result = Rect.union(paths.lazy.map(\.bounds))
        guard let stroke, var box = result else { return result }
        // Square caps reach out diagonally.
        if stroke.profile != nil { return box.expanded(by: stroke.reach * 2.0.squareRoot() + tolerance) }
        box = box.expanded(by: (stroke.width / 2) * 2.0.squareRoot())
        for path in paths {
            if stroke.join == .miter, path.nodes.count > 2 {
                for point in path.miterTips(width: stroke.width) { box = box.union(point) }
            }
            if stroke.hasArrow {
                for arrow in path.arrowedStroke(stroke).arrows {
                    if let b = arrow.bounds { box = box.union(b) }
                }
            }
        }
        result = box
        return result
    }
}

extension PathData {
    /// Outer points of the miter joins that stay within the miter limit.
    func miterTips(width: Double) -> [Vec2] {
        var tips: [Vec2] = []
        let count = nodes.count
        let joins = closed ? 0..<count : 1..<(count - 1)
        for i in joins {
            let previous = nodes[(i + count - 1) % count]
            let node = nodes[i]
            let next = nodes[(i + 1) % count]
            var into = node.hasInPoint ? node.inPoint : previous.outPoint
            var out = node.hasOutPoint ? node.outPoint : next.inPoint
            if into == node.anchor { into = previous.anchor }
            if out == node.anchor { out = next.anchor }
            let a = (into - node.anchor).normalized
            let b = (out - node.anchor).normalized
            let angle = acos(min(1, max(-1, a.dot(b))))
            let half = sin(angle / 2)
            guard half > 1 / LineStyle.miterLimit else { continue }
            let direction = Vec2.midpoint(a, b).normalized
            tips.append(node.anchor - direction * (width / half / 2))
        }
        return tips
    }
}
