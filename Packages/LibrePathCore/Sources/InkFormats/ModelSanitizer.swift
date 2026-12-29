import Foundation
import InkGeometry
import InkModel

/// Decoding bypasses the model initializers that keep values in range, so data
/// read from disk or the clipboard is pushed back through them. Valid values
/// are left exactly as they were.
enum ModelSanitizer {
    static let coordinateLimit = 1e9

    static func number(_ v: Double, fallback: Double = 0) -> Double {
        guard v.isFinite else { return fallback }
        return min(coordinateLimit, max(-coordinateLimit, v))
    }

    static func size(_ v: Double) -> Double { max(0, number(v)) }

    static func guides(_ guides: [RulerGuide]?) -> [RulerGuide]? {
        let valid = (guides ?? []).filter { $0.position.isFinite && abs($0.position) <= coordinateLimit }.prefix(500)
        return valid.isEmpty ? nil : Array(valid)
    }

    static func point(_ p: Vec2) -> Vec2 { Vec2(number(p.x), number(p.y)) }

    static func transform(_ t: Transform) -> Transform {
        Transform(a: number(t.a), b: number(t.b), c: number(t.c), d: number(t.d), tx: number(t.tx), ty: number(t.ty))
    }

    static func path(_ p: PathData) -> PathData {
        PathData(nodes: p.nodes.map {
            BezierNode(inPoint: point($0.inPoint), anchor: point($0.anchor), outPoint: point($0.outPoint))
        }, closed: p.closed)
    }

    static func color(_ c: InkColor) -> InkColor {
        InkColor(hue: c.hue, saturation: c.saturation, brightness: c.brightness, alpha: c.alpha)
    }

    static func gradient(_ g: InkGradient) -> InkGradient {
        let stops = g.stops.map { GradientStop(color: color($0.color), ratio: $0.ratio.isFinite ? $0.ratio : 0) }
        // The initializer sorts and guarantees at least one stop.
        return InkGradient(kind: g.kind, stops: stops)
    }

    /// Mask contents are handled by the caller.
    static func style(_ s: Style) -> Style {
        var result = s
        switch s.fill {
        case .color(let c): result.fill = .color(color(c))
        case .gradient(let g): result.fill = .gradient(gradient(g))
        case .pattern(let p): result.fill = .pattern(pattern(p))
        case nil: break
        }
        if let t = s.fillTransform {
            result.fillTransform = FillTransform(start: point(t.start), end: point(t.end), transform: transform(t.transform))
        }
        if var stroke = s.stroke {
            stroke.width = size(stroke.width)
            stroke.color = color(stroke.color)
            stroke.dash = stroke.dash.map { size($0) }
            stroke.profile = stroke.profile.flatMap(profile)
            stroke.brush = stroke.brush.map { b in
                PathBrush(pattern: b.pattern, spacing: number(b.spacing), offset: number(b.offset), bends: b.bends,
                          turns: b.turns, stopsAtCorners: b.stopsAtCorners, flips: b.flips)
            }
            result.stroke = stroke
        }
        result.masked = nil
        return result
    }

    /// A profile limits itself as it is made; one that changes nothing is not worth its cost.
    static func profile(_ p: WidthProfile) -> WidthProfile? {
        guard let limited = WidthProfile(p.stops), !limited.isUniform else { return nil }
        return limited
    }

    static func pattern(_ p: PatternFill) -> PatternFill {
        var result = p
        result.gap = point(p.gap)
        func share(_ v: Double) -> Double { min(1, max(0, number(v))) }
        result.scatter.turn = share(p.scatter.turn)
        result.scatter.resize = share(p.scatter.resize)
        result.scatter.shift = share(p.scatter.shift)
        let sizes = PatternScatter.noiseSizes
        result.scatter.noiseSize = min(sizes.upperBound, max(sizes.lowerBound, number(p.scatter.noiseSize)))
        return result
    }

    static func replicator(_ r: Replicator) -> Replicator {
        func count(_ v: Int, _ upper: Int) -> Int { min(upper, max(1, v)) }
        var result = r
        result.frame = transform(r.frame)
        switch r.layout {
        case .symmetry(let origin, let angle, let order, let reflect):
            result.layout = .symmetry(origin: point(origin), angle: number(angle),
                                      order: count(order, Replicator.maximumOrder), reflect: reflect)
        case .grid(let columns, let rows, let step, let stagger):
            result.layout = .grid(columns: count(columns, Replicator.maximumSide),
                                  rows: count(rows, Replicator.maximumSide), step: point(step),
                                  stagger: number(stagger))
        case .radial(let center, let copies, let sweep):
            result.layout = .radial(center: point(center), count: count(copies, Replicator.maximumCopies),
                                    sweep: number(sweep))
        }
        return result
    }

    /// Nil when nothing usable is left.
    static func effects(_ stack: EffectStack) -> EffectStack? {
        var result = stack
        result.frame = transform(stack.frame)
        guard result.frame.inverted() != nil else { return nil }
        result.effects = stack.effects.prefix(EffectStack.maximumEffects).compactMap { effect in
            var effect = effect
            guard let kind = effectKind(effect.kind) else { return nil }
            effect.kind = kind
            return effect
        }
        return result.effects.isEmpty ? nil : result
    }

    private static func effectKind(_ kind: Effect.Kind) -> Effect.Kind? {
        func unit(_ v: Double) -> Double { min(1, max(-1, number(v))) }
        switch kind {
        case .warp(var warp):
            warp.bend = unit(warp.bend)
            warp.horizontal = unit(warp.horizontal)
            warp.vertical = unit(warp.vertical)
            return .warp(warp)
        case .envelope(var mesh):
            guard mesh.isValid else { return nil }
            mesh.points = mesh.points.map { Vec2(min(1e4, max(-1e4, $0.x)), min(1e4, max(-1e4, $0.y))) }
            return .envelope(mesh)
        case .twirl(let angle):
            return .twirl(angle: min(100, max(-100, number(angle))))
        case .roughen(let amount, let detail, let smooth, let seed):
            return .roughen(size: size(amount), detail: min(1000, size(detail)), smooth: smooth, seed: seed)
        case .zigzag(let amplitude, let ridges, let smooth):
            return .zigzag(amplitude: number(amplitude), ridges: min(100, max(1, ridges)), smooth: smooth)
        case .puckerBloat(let amount):
            return .puckerBloat(amount: unit(amount))
        case .tweak(let amount, let seed):
            return .tweak(amount: point(amount), seed: seed)
        case .roundCorners(let radius):
            return .roundCorners(radius: size(radius))
        case .offset(let distance, let join):
            return .offset(distance: number(distance), join: join)
        }
    }

    static let maximumTiles = 200

    /// Drops tiles that would take part in filling themselves.
    static func acyclic(_ tiles: [PatternID: PatternTile]) -> [PatternID: PatternTile] {
        func used(_ tile: PatternTile) -> Set<PatternID> {
            var result: Set<PatternID> = []
            for element in tile.elements {
                element.forEachDescendant {
                    result.formUnion($0.style?.patternIDs ?? [])
                }
            }
            return result
        }
        let edges = tiles.mapValues(used)
        // Peel off the tiles that depend on nothing left; what remains is cyclic.
        var safe: Set<PatternID> = []
        var grew = true
        while grew {
            grew = false
            for (id, targets) in edges where !safe.contains(id)
                && targets.allSatisfy({ safe.contains($0) || tiles[$0] == nil }) {
                safe.insert(id)
                grew = true
            }
        }
        return tiles.filter { safe.contains($0.key) }
    }

    static func shadow(_ s: DropShadow) -> DropShadow {
        DropShadow(color: color(s.color), radius: size(s.radius), offset: number(s.offset), angle: number(s.angle))
    }

    static func box(_ b: TextBox) -> TextBox {
        var result = b
        result.fontSize = size(b.fontSize)
        result.width = size(b.width)
        result.transform = transform(b.transform)
        return result
    }

    static func run(_ r: TextRun) -> TextRun {
        var result = r
        result.fontSize = size(r.fontSize)
        result.startOffset = number(r.startOffset)
        result.transform = transform(r.transform)
        return result
    }
}
