import CoreGraphics
import CoreText
import Foundation
import InkCoreGraphics
import InkEditing
import InkGeometry
import InkModel
import QuartzCore

/// Draws editing chrome with shape layers, in view coordinates, so that line
/// widths and handle sizes stay constant at every zoom.
@MainActor
final class OverlayRenderer {
    let root = CALayer()
    private var pool: [CAShapeLayer] = []
    private var used = 0
    /// Object outlines in document coordinates, kept while the objects are.
    private var outlines: [OutlineKey: (source: [[PathData]], path: CGPath)] = [:]
    private let badge = CATextLayer()
    private static let badgeFont = CTFontCreateUIFontForLanguage(.emphasizedSystem, 13, nil)
        ?? CTFontCreateWithName("Helvetica-Bold" as CFString, 13, nil)
    private let badgeBack = CAShapeLayer()
    var displayScale = 2.0

    /// Larger on touch screens.
    var handleSize = 8.0

    private struct Paint: Hashable {
        var stroke: InkColor?
        var fill: InkColor?
        var width: Double = 1
        var dash: [Double] = []
        var round = false
        /// Lifts grips off the artwork.
        var shadow = false
    }

    /// Lines that lie together in one layer.
    private struct Lines: Hashable {
        var color: InkColor
        var moved: Transform?
    }

    /// Leaves the movement out, so that a drag finds what it built before.
    private struct OutlineKey: Hashable {
        var color: InkColor
        var moves: Bool
    }

    private enum Entry {
        case shapes(Paint)
        case lines(Lines)
    }

    /// Most dots at once; zooming in brings them back.
    private static let pointLimit = 6000
    private static let guideColor = InkColor(red: 1, green: 0.18, blue: 0.57)
    private static let rulerColor = InkColor(red: 0, green: 0.68, blue: 0.9)
    private static let removal = InkColor(red: 0.95, green: 0.24, blue: 0.21)
    private static let accent = InkColor(red: 0.176, green: 0.373, blue: 0.937)

    func draw(_ primitives: [OverlayPrimitive], viewport: Viewport) {
        // Primitives sharing a paint go into one path; order of first use is kept.
        var order: [Entry] = []
        var paths: [Paint: CGMutablePath] = [:]
        var lines: [Lines: [[PathData]]] = [:]

        func path(_ paint: Paint) -> CGMutablePath {
            if let existing = paths[paint] { return existing }
            let created = CGMutablePath()
            paths[paint] = created
            order.append(.shapes(paint))
            return created
        }

        func view(_ p: Vec2) -> CGPoint { viewport.toView(p).cgPoint }
        func square(_ p: Vec2, _ size: Double) -> CGRect {
            let c = view(p)
            return CGRect(x: c.x - size / 2, y: c.y - size / 2, width: size, height: size)
        }

        let t = viewport.transform
        var label: (Vec2, String)?

        for primitive in primitives {
            switch primitive {
            case .outline(let data, let color):
                path(Paint(stroke: color)).add(data.transformed(Transform(t)))
            case .outlines(let contours, let color, let moved):
                let key = Lines(color: color, moved: moved)
                if lines[key] == nil { order.append(.lines(key)) }
                lines[key, default: []].append(contours)
            case .quad(let corners, let color):
                path(Paint(stroke: color)).addLines(between: corners.map(view) + [view(corners[0])])
            case .anchor(let p, let selected, let color):
                path(Paint(stroke: selected ? .white : color, fill: selected ? color : .white, width: 1.5))
                    .addRect(square(p, handleSize))
            case .points(let points, let color):
                // A little beyond the edges, so that no dot is cut in half.
                let area = viewport.visibleDocumentRect
                let near = points.filter { area.contains($0) }
                guard near.count <= Self.pointLimit else { continue }
                let dots = path(Paint(stroke: .white, fill: color, width: 1))
                for point in near { dots.addEllipse(in: square(point, handleSize * 0.7)) }
            case .controlHandle(let p, let from, let color):
                let line = path(Paint(stroke: color.withAlpha(0.7)))
                line.move(to: view(from))
                line.addLine(to: view(p))
                path(Paint(stroke: .white, fill: color, width: 1.5)).addEllipse(in: square(p, handleSize))
            case .marquee(let rect):
                // Its sides follow the page, which may be turned.
                let box = path(Paint(stroke: Self.accent, fill: Self.accent.withAlpha(0.08)))
                box.addLines(between: [rect.origin, Vec2(rect.maxX, rect.minY), Vec2(rect.maxX, rect.maxY),
                                       Vec2(rect.minX, rect.maxY)].map(view))
                box.closeSubpath()
            case .lasso(let points, let closed):
                // A lasso shows what it will enclose; a line is just the line.
                let stroke = path(closed
                    ? Paint(stroke: Self.accent, fill: Self.accent.withAlpha(0.08), width: 1.5, dash: [5, 4], round: true)
                    : Paint(stroke: Self.accent, width: 2, round: true))
                stroke.addLines(between: points.map(view))
                if closed { stroke.closeSubpath() }
            case .guide(let a, let b):
                let line = path(Paint(stroke: Self.guideColor))
                line.move(to: view(a))
                line.addLine(to: view(b))
            case .pivot(let p):
                let target = path(Paint(stroke: Self.accent, width: 1.5))
                let c = view(p)
                target.addEllipse(in: square(p, handleSize * 1.5))
                target.move(to: CGPoint(x: c.x - handleSize * 1.5, y: c.y))
                target.addLine(to: CGPoint(x: c.x + handleSize * 1.5, y: c.y))
                target.move(to: CGPoint(x: c.x, y: c.y - handleSize * 1.5))
                target.addLine(to: CGPoint(x: c.x, y: c.y + handleSize * 1.5))
            case .rulerGuide(let guide, let active):
                let area = viewport.visibleDocumentRect
                let line = path(Paint(stroke: Self.rulerColor, width: active ? 2 : 1))
                let at = guide.position
                line.move(to: view(guide.axis == .vertical ? Vec2(at, area.minY) : Vec2(area.minX, at)))
                line.addLine(to: view(guide.axis == .vertical ? Vec2(at, area.maxY) : Vec2(area.maxX, at)))
            case .note(let p, let text):
                label = (p, text)
            case .axis(let a, let b):
                // Light under dark, to show on any artwork.
                for paint in [Paint(stroke: InkColor.white.withAlpha(0.7), width: 3),
                              Paint(stroke: Self.accent, width: 1)] {
                    let line = path(paint)
                    line.move(to: view(a))
                    line.addLine(to: view(b))
                }
            case .puck(let p):
                path(Paint(stroke: Self.accent, fill: .white, width: 1.5, shadow: true))
                    .addEllipse(in: square(p, handleSize * 2))
                path(Paint(stroke: nil, fill: Self.accent)).addEllipse(in: square(p, handleSize * 0.7))
            case .grip(let p):
                path(Paint(stroke: Self.accent, fill: .white, width: 1.5, shadow: true))
                    .addEllipse(in: square(p, handleSize * 1.1))
            case .knob(let p):
                path(Paint(stroke: Self.accent, fill: .white, width: 1.5, shadow: true))
                    .addEllipse(in: square(p, handleSize * 1.4))
            case .gradientAxis(let a, let b):
                for paint in [Paint(stroke: .white, width: 3), Paint(stroke: .gray, width: 1)] {
                    let line = path(paint)
                    line.move(to: view(a))
                    line.addLine(to: view(b))
                }
            case .gradientHandle(let p, let color):
                path(Paint(stroke: color, fill: .white, width: 2)).addEllipse(in: square(p, handleSize * 1.5))
            case .textHandle(let p, let color):
                path(Paint(stroke: .white, fill: color, width: 1.5)).addEllipse(in: square(p, handleSize * 1.25))
            case .label(let p, let handle, let text):
                label = (p, "\(handle.title) \(text)")
            case .region(let contours, let state):
                let paint = switch state {
                case .idle: Paint(stroke: Self.accent.withAlpha(0.45))
                case .joined: Paint(stroke: nil, fill: Self.accent.withAlpha(0.12))
                case .picked: Paint(stroke: Self.accent, fill: Self.accent.withAlpha(0.35), width: 2)
                case .removing: Paint(stroke: Self.removal, fill: Self.removal.withAlpha(0.35), width: 2)
                case .removed: Paint(stroke: Self.removal.withAlpha(0.6), dash: [3, 3])
                }
                for contour in contours { path(paint).add(contour.transformed(Transform(t))) }
            case .sample(let p, let color):
                // Above the pointer, so that a fingertip does not hide it.
                let c = view(p)
                let ring = CGRect(x: c.x - 24, y: c.y - 80, width: 48, height: 48)
                path(Paint(stroke: .gray, width: 7)).addEllipse(in: ring)
                path(Paint(stroke: .white, fill: color, width: 5)).addEllipse(in: ring)
            case .brush(let points, let width):
                let line = path(Paint(stroke: InkColor.gray.withAlpha(0.4), width: width * viewport.scale, round: true))
                if let first = points.first {
                    line.move(to: view(first))
                    for p in points { line.addLine(to: view(p)) }
                }
            }
        }

        used = 0
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        var kept: [OutlineKey: (source: [[PathData]], path: CGPath)] = [:]
        for entry in order {
            switch entry {
            case .shapes(let paint):
                show(paths[paint], paint)
            case .lines(let key):
                let cacheKey = OutlineKey(color: key.color, moves: key.moved != nil)
                let source = lines[key] ?? []
                let known = outlines[cacheKey]
                let path = known?.source == source ? known!.path : outline(source)
                kept[cacheKey] = (source, path)
                show(path, key.color, moved: key.moved ?? .identity, by: t)
            }
        }
        outlines = kept
        for index in used..<pool.count {
            pool[index].path = nil
        }
        show(label.map { (view($0.0), $0.1) })
        CATransaction.commit()
    }

    private func show(_ path: CGPath?, _ paint: Paint, transform: CGAffineTransform = .identity) {
        let layer = nextLayer()
        if layer.path !== path { layer.path = path }
        layer.setAffineTransform(transform)
        layer.strokeColor = paint.stroke?.cgColor
        layer.fillColor = paint.fill?.cgColor
        layer.lineWidth = paint.width
        layer.lineDashPattern = paint.dash.isEmpty ? nil : paint.dash.map { NSNumber(value: $0) }
        layer.lineCap = paint.round ? .round : .butt
        layer.lineJoin = paint.round ? .round : .miter
        layer.shadowOpacity = paint.shadow ? 0.25 : 0
        layer.shadowRadius = 2
        layer.shadowOffset = CGSize(width: 0, height: 1)
    }

    /// Shows outlines in document coordinates by placing their layer, with the
    /// line made as much thinner as the layer makes it wider.
    private func show(_ path: CGPath, _ color: InkColor, moved: Transform, by viewport: CGAffineTransform) {
        var movement = CGAffineTransform(a: moved.a, b: moved.b, c: moved.c, d: moved.d, tx: moved.tx, ty: moved.ty)
        var path = path
        // A stretched layer would stretch its line too, so then the path moves.
        let across = moved.a * moved.a + moved.b * moved.b
        let down = moved.c * moved.c + moved.d * moved.d
        if abs(across - down) > 1e-9 * across || abs(moved.a * moved.c + moved.b * moved.d) > 1e-9 * across {
            path = path.copy(using: &movement) ?? path
            movement = .identity
        }
        let transform = movement.concatenating(viewport)
        let scale = (transform.a * transform.a + transform.b * transform.b).squareRoot()
        show(path, Paint(stroke: color, width: 1 / scale), transform: transform)
    }

    private func outline(_ source: [[PathData]]) -> CGPath {
        if source.count == 1 { return CGPath.make(source[0]) }
        let result = CGMutablePath()
        for contours in source { result.addPath(CGPath.make(contours)) }
        return result
    }

    /// A small dark capsule above the grip being dragged, clear of a fingertip.
    private func show(_ label: (point: CGPoint, text: String)?) {
        badge.isHidden = label == nil
        badgeBack.isHidden = label == nil
        guard let label else { return }
        if badge.superlayer == nil {
            badgeBack.fillColor = InkColor(white: 0.12).withAlpha(0.9).cgColor
            badge.alignmentMode = .center
            // Above the shapes, which are added as they are needed.
            badgeBack.zPosition = 1
            badge.zPosition = 2
            root.addSublayer(badgeBack)
            root.addSublayer(badge)
        }
        let text = NSAttributedString(string: label.text, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): Self.badgeFont,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): InkColor.white.cgColor,
        ])
        let width = CTLineGetTypographicBounds(CTLineCreateWithAttributedString(text), nil, nil, nil).rounded(.up) + 20
        let frame = CGRect(x: label.point.x - width / 2, y: label.point.y - 24 - handleSize * 2.5, width: width, height: 24)
        badgeBack.path = CGPath(roundedRect: frame, cornerWidth: 12, cornerHeight: 12, transform: nil)
        badge.string = text
        badge.contentsScale = displayScale
        badge.frame = frame.offsetBy(dx: 0, dy: 4)
    }

    private func nextLayer() -> CAShapeLayer {
        if used == pool.count {
            let layer = CAShapeLayer()
            pool.append(layer)
            root.addSublayer(layer)
        }
        used += 1
        return pool[used - 1]
    }
}

private extension InkColor {
    static let gray = InkColor(white: 0.5)
}
