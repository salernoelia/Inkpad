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
        case nil: break
        }
        if let t = s.fillTransform {
            result.fillTransform = FillTransform(start: point(t.start), end: point(t.end), transform: transform(t.transform))
        }
        if var stroke = s.stroke {
            stroke.width = size(stroke.width)
            stroke.color = color(stroke.color)
            stroke.dash = stroke.dash.map { size($0) }
            result.stroke = stroke
        }
        result.masked = nil
        return result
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
