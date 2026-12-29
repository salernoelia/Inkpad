import Foundation
import InkGeometry

/// The box an effect works on. A side without length borrows half of the other,
/// so that a straight line can be bent too.
public struct EffectSpace: Sendable {
    public var center: Vec2
    public var half: Vec2

    public init(_ box: Rect) {
        center = box.center
        var w = box.width / 2
        var h = box.height / 2
        let least = max(w, h) * 1e-6
        if w <= least { w = h > 0 ? h / 2 : 1 }
        if h <= least { h = box.width > 0 ? w / 2 : 1 }
        half = Vec2(w, h)
    }

    var step: Double { max(half.x, half.y) * 1e-4 }

    /// From the unit box, 0 to 1, and back.
    public func point(unit p: Vec2) -> Vec2 {
        Vec2(center.x + (p.x * 2 - 1) * half.x, center.y + (p.y * 2 - 1) * half.y)
    }

    public func unit(_ p: Vec2) -> Vec2 {
        Vec2(((p.x - center.x) / half.x + 1) / 2, ((p.y - center.y) / half.y + 1) / 2)
    }
}

/// The preset distortions. `u` and `v` run from -1 to 1 across the box, y down.
public struct WarpField: PointField {
    var warp: Warp
    var space: EffectSpace

    public init(_ warp: Warp, box: Rect) {
        self.warp = warp
        space = EffectSpace(box)
    }

    public var step: Double { space.step }

    public func map(_ p: Vec2) -> Vec2 {
        let d = p - space.center
        let u = d.x / space.half.x
        let v = d.y / space.half.y
        var q = d
        if warp.bend != 0 {
            if warp.axis == .vertical {
                let r = styled(Vec2(d.y, d.x), v, u, space.half.y, space.half.x)
                q = Vec2(r.y, r.x)
            } else {
                q = styled(d, u, v, space.half.x, space.half.y)
            }
        }
        // Tapering means the same whichever way the style runs.
        q.x *= 1 + warp.vertical * v
        q.y *= 1 + warp.horizontal * u
        return space.center + q
    }

    private func styled(_ p: Vec2, _ u: Double, _ v: Double, _ w: Double, _ h: Double) -> Vec2 {
        let b = warp.bend
        switch warp.style {
        case .arc:
            return arc(u, v, w, h)
        case .arcLower:
            return p + (arc(u, v, w, h) - p) * ((1 + v) / 2)
        case .arcUpper:
            return p + (arc(u, v, w, h) - p) * ((1 - v) / 2)
        case .arch:
            return Vec2(p.x, p.y - b * h * (1 - u * u))
        case .bulge:
            return Vec2(p.x, p.y + b * h * v * (1 - u * u))
        case .shellLower:
            return Vec2(p.x, p.y + b * h * v * (1 - u * u) * (1 + v) / 2)
        case .shellUpper:
            return Vec2(p.x, p.y + b * h * v * (1 - u * u) * (1 - v) / 2)
        case .flag:
            return Vec2(p.x, p.y + b * h * sin(.pi * u))
        case .wave:
            return Vec2(p.x, p.y + b * h * sin(.pi * u) * (1 - v * v))
        case .fish:
            return Vec2(p.x, p.y * (1 + b * cos(.pi * u)))
        case .rise:
            return Vec2(p.x, p.y - b * h * (3 * u - u * u * u) / 2)
        case .fisheye:
            let r = (u * u + v * v).squareRoot()
            guard r < 1, r > 0 else { return p }
            return p * (pow(r, 1 / max(0.05, 1 + b)) / r)
        case .inflate:
            return p * (1 + b * (1 - u * u) * (1 - v * v))
        case .squeeze:
            return Vec2(p.x * (1 - b * (1 - v * v) / 2), p.y)
        case .twist:
            let r = (u * u + v * v).squareRoot()
            guard r < 1 else { return p }
            let turned = Transform.rotation(b * .pi * (1 - r)).applyVector(Vec2(u, v))
            return Vec2(turned.x * w, turned.y * h)
        }
    }

    /// Wraps the box onto a ring. The ring never gets tighter than the box is
    /// tall, or a tall shape would fold through its centre.
    private func arc(_ u: Double, _ v: Double, _ w: Double, _ h: Double) -> Vec2 {
        let sweep = warp.bend * .pi / 2
        let radius = max(w / abs(sweep), h) * (sweep < 0 ? -1 : 1)
        let r = radius - v * h
        let angle = u * sweep
        // R − r·cos θ, written so that a slight bend keeps its precision.
        let half = sin(angle / 2)
        return Vec2(r * sin(angle), v * h + r * 2 * half * half)
    }
}

struct EnvelopeField: PointField {
    var envelope: Envelope
    var space: EffectSpace

    init(_ envelope: Envelope, box: Rect) {
        self.envelope = envelope
        space = EffectSpace(box)
    }

    var step: Double { space.step }

    func map(_ p: Vec2) -> Vec2 { space.point(unit: envelope.map(space.unit(p))) }
}

struct TwirlField: PointField {
    var angle: Double
    var center: Vec2
    var radius: Double

    init(angle: Double, box: Rect) {
        self.angle = angle
        center = box.center
        radius = max(1e-6, Vec2(box.width, box.height).length / 2)
    }

    var step: Double { radius * 1e-4 }

    func map(_ p: Vec2) -> Vec2 {
        let d = p - center
        let r = d.length / radius
        guard r < 1 else { return p }
        return center + Transform.rotation(angle * (1 - r)).applyVector(d)
    }
}

/// Several fields run one after the other in the space of an effect frame.
/// Fusing them means outlines are only split up once.
struct FusedField: PointField {
    var inverse: Transform
    var fields: [any PointField]
    var frame: Transform
    var step: Double

    init(fields: [any PointField], frame: Transform, inverse: Transform) {
        self.fields = fields
        self.frame = frame
        self.inverse = inverse
        let scale = abs(frame.determinant).squareRoot()
        step = max(1e-9, (fields.map(\.step).min() ?? 1e-3) * scale)
    }

    func map(_ p: Vec2) -> Vec2 {
        var q = inverse.apply(p)
        for field in fields { q = field.map(q) }
        let result = frame.apply(q)
        return result.isFinite ? result : p
    }
}
