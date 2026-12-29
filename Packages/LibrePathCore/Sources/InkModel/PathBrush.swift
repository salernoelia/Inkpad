import Foundation
import InkGeometry
import Synchronization

/// A pattern's tile repeated along a line instead of plain colour. The width of the line is the
/// height of the tiles, so its profile makes them larger and smaller along the way.
public struct PathBrush: Hashable, Sendable, Codable {
    public var pattern: PatternID
    /// Space between tiles as a share of their length; negative values overlap them.
    public var spacing: Double
    /// How far all tiles are moved along the path, as a share of the way from one to the next.
    public var offset: Double
    /// Bends tiles with the path. Otherwise each keeps its shape and is only put in its place.
    public var bends: Bool
    /// Turns unbent tiles with the path; without it they stay upright.
    public var turns: Bool
    /// Fits whole tiles between corners, instead of letting them run around.
    public var stopsAtCorners: Bool
    /// Puts the other side of the tiles up.
    public var flips: Bool

    public static let spacings = -0.9...5.0
    /// Most tiles drawn along one element.
    public static let limit = 400

    public init(pattern: PatternID, spacing: Double = 0, offset: Double = 0, bends: Bool = true, turns: Bool = true,
                stopsAtCorners: Bool = true, flips: Bool = false) {
        self.pattern = pattern
        self.spacing = min(Self.spacings.upperBound, max(Self.spacings.lowerBound, spacing))
        self.offset = offset - offset.rounded(.down)
        self.bends = bends
        self.turns = turns
        self.stopsAtCorners = stopsAtCorners
        self.flips = flips
    }
}

/// A stretch of a path, with a quick way to find places on it by distance.
private struct Stretch: Sendable {
    let segments: [BezierSegment]
    let closed: Bool
    /// Where on the whole path this begins, and how long that is.
    let start: Double
    let whole: Double
    private let distances: [Double]
    private static let steps = 24

    var length: Double { distances[distances.count - 1] }

    init(_ segments: [BezierSegment], closed: Bool, start: Double, whole: Double) {
        // With its handles at thirds a straight line runs at an even speed.
        let segments = segments.map { s in
            s.isLine ? BezierSegment(p0: s.p0, c1: s.p0.lerp(to: s.p1, 1 / 3), c2: s.p0.lerp(to: s.p1, 2 / 3), p1: s.p1) : s
        }
        self.segments = segments
        self.closed = closed
        self.start = start
        self.whole = whole
        var distances = [0.0]
        for segment in segments {
            var before = 0.0
            for k in 1...Self.steps {
                let next = max(before, segment.length(upTo: Double(k) / Double(Self.steps)))
                distances.append(distances[distances.count - 1] + next - before)
                before = next
            }
        }
        self.distances = distances
    }

    /// Beyond the ends an open stretch goes straight on.
    func place(_ distance: Double) -> (point: Vec2, tangent: Vec2) {
        var distance = distance
        if closed { distance -= (distance / length).rounded(.down) * length }
        let inside = min(length, max(0, distance))
        var low = 0, high = distances.count - 1
        while high - low > 1 {
            let middle = (low + high) / 2
            if distances[middle] <= inside { low = middle } else { high = middle }
        }
        let span = distances[high] - distances[low]
        let segment = segments[low / Self.steps]
        let begin = Double(low % Self.steps) / Double(Self.steps)
        var t = begin + (span > 0 ? (inside - distances[low]) / span : 0) / Double(Self.steps)
        // The speed changes within a step too; two corrections make up for it.
        for _ in 0..<2 {
            let speed = segment.derivative(at: t).length
            guard speed > 1e-9 else { break }
            let covered = (t - begin) / 6 * (segment.derivative(at: begin).length
                + 4 * segment.derivative(at: (begin + t) / 2).length + speed)
            t = min(begin + 1 / Double(Self.steps), max(begin, t - (covered - (inside - distances[low])) / speed))
        }
        let tangent = segment.tangent(at: t).normalized
        return (segment.point(at: t) + tangent * (distance - inside), tangent)
    }

    /// The share of the whole path at a distance along this stretch.
    func share(_ distance: Double) -> Double { whole > 0 ? min(1, max(0, (start + distance) / whole)) : 0 }

    static func of(_ path: PathData, splitting: Bool) -> [Stretch] {
        let segments = path.segments.filter { $0.length > 1e-6 }
        guard !segments.isEmpty else { return [] }
        let lengths = segments.map(\.length)
        let whole = lengths.reduce(0, +)
        /// Whether the path turns sharply where segment `i` begins.
        func isCorner(_ i: Int) -> Bool {
            let before = segments[(i + segments.count - 1) % segments.count].tangent(at: 1).normalized
            return before.dot(segments[i].tangent(at: 0).normalized) < cos(.pi / 6)
        }
        let corners = splitting ? segments.indices.filter { ($0 > 0 || path.closed) && isCorner($0) } : []
        guard !corners.isEmpty else { return [Stretch(segments, closed: path.closed, start: 0, whole: whole)] }
        var starts = path.closed || corners.first == 0 ? corners : [0] + corners
        var ends = Array(starts.dropFirst()) + [segments.count]
        // On a closed path the last stretch may run through the first node.
        if path.closed, let first = starts.first, first > 0 { ends[ends.count - 1] = segments.count + first }
        if starts.isEmpty { (starts, ends) = ([0], [segments.count]) }
        return zip(starts, ends).map { a, b in
            Stretch((a..<b).map { segments[$0 % segments.count] }, closed: false,
                    start: lengths[..<a].reduce(0, +), whole: whole)
        }
    }
}

/// How tiles follow one another along a stretch. Unbent tiles grow and shrink with the line, so
/// the way from one to the next does too: the pace counts in distance as it is for a line of
/// its plain width.
struct Pace: Sendable {
    private let length: Double
    /// What has been counted up to places evenly spread over the length.
    private let counted: [Double]

    var total: Double { counted[counted.count - 1] }

    init(length: Double) {
        self.length = length
        counted = [0, length]
    }

    /// `size` is how large a tile is at a distance, 1 being as drawn.
    init(length: Double, size: (Double) -> Double) {
        let count = 200
        self.length = length
        var counted = [0.0]
        for i in 0..<count {
            // Where a line thins out to nothing, tiles would follow without end.
            let size = max(0.1, size((Double(i) + 0.5) / Double(count) * length))
            counted.append(counted[i] + length / Double(count) / size)
        }
        self.counted = counted
    }

    func distance(at count: Double) -> Double {
        guard count > 0, count < total else { return total > 0 ? count / total * length : 0 }
        var low = 0, high = counted.count - 1
        while high - low > 1 {
            let middle = (low + high) / 2
            if counted[middle] <= count { low = middle } else { high = middle }
        }
        return (Double(low) + (count - counted[low]) / (counted[high] - counted[low])) * length / Double(counted.count - 1)
    }

    func count(at distance: Double) -> Double {
        guard distance > 0, distance < length else { return length > 0 ? distance / length * total : 0 }
        let place = distance / length * Double(counted.count - 1)
        let low = min(counted.count - 2, Int(place))
        return counted[low] + (place - Double(low)) * (counted[low + 1] - counted[low])
    }
}

/// Bends the space of one tile along a path.
private struct RibbonField: PointField {
    let stretch: Stretch
    let middle: Double
    /// How much longer a tile is on the path than in its own space, and how much higher.
    let along: Double
    let across: Double
    let size: Size2
    let flips: Bool
    let widths: WidthProfile.Curve?

    var step: Double { size.width * 0.004 }

    func map(_ p: Vec2) -> Vec2 {
        let distance = middle + (p.x - size.width / 2) * along
        let place = stretch.place(distance)
        var y = (p.y - size.height / 2) * across
        if flips { y = -y }
        if let widths {
            let factors = widths.factors(at: stretch.share(distance))
            y *= y > 0 ? factors.left : factors.right
        }
        return place.point + Vec2(-place.tangent.y, place.tangent.x) * y
    }
}

/// The tiles along the lines of an element.
public struct BrushedStroke: Sendable {
    public var elements: [Element]
    /// How many tiles there are, and how many there would be without a limit.
    public var shown: Int
    public var total: Int
    /// How many tiles the first stretch of the path has, and where it begins.
    public var first: Int
    public var start: Double
    var pace: Pace?
    var bounds: Rect?

    /// How far along the path a place on its first stretch is, counted in tiles.
    public func distance(ofTile tile: Double) -> Double {
        guard let pace, first > 0 else { return start }
        let tile = tile > Double(first) ? tile - Double(first) : tile
        return start + pace.distance(at: tile / Double(first) * pace.total)
    }

    /// The other way round.
    public func tile(at distance: Double) -> Double? {
        guard let pace, first > 0, pace.total > 0 else { return nil }
        return pace.count(at: distance - start) / pace.total * Double(first)
    }
}

final class BrushCache: Sendable {
    static let shared = BrushCache()

    fileprivate struct Key: Hashable {
        var paths: [PathData]
        var width: Double
        var brush: PathBrush
        var profile: WidthProfile?
        var tile: PatternTile
        /// Tiles inside the tile, which its bounds depend on.
        var others: [PatternID: PatternTile]
        var tolerance: Double
    }

    private let entries = Mutex<[Key: BrushedStroke]>([:])

    fileprivate func result(_ key: Key, _ compute: () -> BrushedStroke) -> BrushedStroke {
        if let known = entries.withLock({ $0[key] }) { return known }
        let result = compute()
        entries.withLock {
            if $0.count >= 256 { $0.removeAll() }
            $0[key] = result
        }
        return result
    }
}

extension ElementGeometry {
    /// The tiles painted for an element's stroke, or nil when its stroke is a plain one.
    public func brushed(_ element: Element) -> BrushedStroke? {
        switch element.content {
        case .path, .compoundPath: break
        default: return nil
        }
        guard let stroke = element.style?.visibleStroke, let brush = stroke.brush, let tile = patterns[brush.pattern],
              !tile.elements.isEmpty, tile.size.width > 0, tile.size.height > 0 else { return nil }
        var others: [PatternID: PatternTile] = [:]
        for inner in tile.elements { collectTiles(of: inner, into: &others) }
        let key = BrushCache.Key(paths: element.contours, width: stroke.width, brush: brush, profile: stroke.profile,
                                 tile: tile, others: others, tolerance: tolerance)
        return BrushCache.shared.result(key) { lay(tile, brush, stroke, along: element.contours) }
    }

    /// The element with its tiles as real objects over what else it paints. Tiles never use the
    /// pattern they belong to, which `inner` leaves out in case one does.
    func expandedBrush(_ element: Element) -> (element: Element, inner: ElementGeometry)? {
        guard let brush = element.style?.stroke?.brush, let stroke = brushed(element) else { return nil }
        var inner = self
        inner.patterns[brush.pattern] = nil
        return (Self.replacingStroke(of: element, with: stroke.elements), inner)
    }

    public static func replacingStroke(of element: Element, with tiles: [Element]) -> Element {
        var plain = element
        plain.style?.stroke = nil
        plain.opacity = 1
        plain.blendMode = .normal
        plain.shadow = nil
        plain.effects = nil
        var result = element
        result.content = .group((plain.style?.paintsAnything == true ? [plain] : []) + tiles)
        return result
    }

    private func collectTiles(of element: Element, into result: inout [PatternID: PatternTile]) {
        element.forEachDescendant {
            for id in $0.style?.patternIDs ?? [] where result[id] == nil {
                guard let tile = patterns[id] else { continue }
                result[id] = tile
                for inner in tile.elements { collectTiles(of: inner, into: &result) }
            }
        }
    }

    private func lay(_ tile: PatternTile, _ brush: PathBrush, _ stroke: LineStyle, along paths: [PathData]) -> BrushedStroke {
        var inner = self
        inner.patterns[brush.pattern] = nil
        let resolver = EffectResolver(geometry: inner)
        // Lines in the tile become shapes, as they have to grow and bend with it.
        let prototypes = tile.elements.map { resolver.outliningStrokes(resolver.lowered($0)) }
        let scale = stroke.width / tile.size.height
        let widths = stroke.profile.map(WidthProfile.Curve.init)

        // Whole tiles only: the space between them, or the tiles themselves, give a little.
        let ideal = max(0.01, tile.size.width * scale * (1 + brush.spacing))
        let stretches = paths.flatMap { Stretch.of($0, splitting: brush.stopsAtCorners) }
        func size(_ stretch: Stretch, _ distance: Double) -> Double {
            widths.map { $0.factors(at: stretch.share(distance)) }.map { ($0.left + $0.right) / 2 } ?? 1
        }
        let paces = stretches.map { stretch in
            brush.bends || widths == nil ? Pace(length: stretch.length) : Pace(length: stretch.length) { size(stretch, $0) }
        }
        let counts = paces.map { Int(max(1, min(1e6, ($0.total / ideal).rounded()))) }
        let total = counts.reduce(0, +)

        var elements: [Element] = []
        var shown = 0
        var resampler = PathResampler(tolerance: tolerance / 2, maximumDepth: 5, budget: 60_000)
        for ((stretch, pace), count) in zip(zip(stretches, paces), counts) {
            let step = pace.total / Double(count)
            for i in 0..<count where shown < PathBrush.limit {
                shown += 1
                var middle = (Double(i) + 0.5 + brush.offset) * step
                if middle > pace.total { middle -= pace.total }
                middle = pace.distance(at: middle)
                if brush.bends {
                    if resampler.isExhausted { resampler = PathResampler(tolerance: tolerance * 2, maximumDepth: 1) }
                    let field = RibbonField(stretch: stretch, middle: middle, along: scale * step / ideal, across: scale,
                                            size: tile.size, flips: brush.flips, widths: widths)
                    elements += prototypes.map { Self.bent($0, by: field, &resampler) }
                } else {
                    let place = stretch.place(middle)
                    let size = scale * size(stretch, middle)
                    guard size > 1e-6 else { continue }
                    let transform = Transform.translation(-tile.size.width / 2, -tile.size.height / 2)
                        .concatenating(.scale(size, brush.flips ? -size : size))
                        .concatenating(.rotation(brush.turns ? place.tangent.angle : 0))
                        .concatenating(.translation(place.point))
                    elements += prototypes.map { $0.transformed(transform) }
                }
            }
        }
        return BrushedStroke(elements: elements, shown: shown, total: total, first: counts.first ?? 0,
                             start: stretches.first?.start ?? 0, pace: paces.first,
                             bounds: Rect.union(elements.map { inner.styleBounds(of: $0) }))
    }

    private static func bent(_ element: Element, by field: RibbonField, _ resampler: inout PathResampler) -> Element {
        if case .group(let children) = element.content {
            return element.regrouped(children.map { bent($0, by: field, &resampler) })
        }
        var result = element
        /// The map at one place, for what cannot be bent.
        func flat(at p: Vec2) -> Transform {
            var linear = field.jacobian(at: p)
            let moved = field.map(p) - linear.applyVector(p)
            (linear.tx, linear.ty) = (moved.x, moved.y)
            return linear
        }
        switch element.content {
        case .path(_, var style), .compoundPath(_, var style):
            if let placement = style.fillTransform, let center = Rect.union(element.contours.map(\.bounds))?.center {
                style.fillTransform = placement.applying(flat(at: center))
            }
            style.masked = style.masked?.map { bent($0, by: field, &resampler) }
            let contours = element.contours.map { resampler.deform($0, by: field) }
            if case .path = element.content { result.content = .path(contours[0], style) } else {
                result.content = .compoundPath(contours, style)
            }
        case .image(let id, let transform):
            result.content = .image(id, transform.concatenating(flat(at: Vec2(field.size.width / 2, field.size.height / 2))))
        default: break
        }
        return result
    }
}
