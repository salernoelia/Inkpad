import CoreGraphics
import Foundation
import InkCoreGraphics
import InkEditing
import InkGeometry
import InkModel
import QuartzCore

/// Shows the freehand stroke in progress, painting each part of it once. The
/// part that keeps its shape goes into small bitmaps, the end that may still
/// change into a picture of its own, and a filled shape lies underneath.
/// Everything is in document coordinates.
@MainActor
final class LiveInk {
    static let tilePixels = 256
    /// Segments painted in one go. A width profile holds no more stops than
    /// these take with the lead into them.
    private static let run = 30

    private struct Key: Hashable {
        var column: Int
        var row: Int
    }

    private struct Tile {
        let context: CGContext
        let layer: CALayer
    }

    let stroke: LiveStroke
    let root = CALayer()
    private let fill = CAShapeLayer()
    /// Carries the colour's alpha, so that where paint is laid over paint it
    /// does not get darker.
    private let ink = CALayer()
    private let done = CALayer()
    private let tail = CALayer()

    private var tiles: [Key: Tile] = [:]
    private var scale = 0.0
    /// How many points, from the start, are painted in the tiles.
    private var painted = 0
    private var variable = false
    private let outline = CGMutablePath()
    private var outlined = 0

    var tileCount: Int { tiles.count }

    private static let still: [String: any CAAction] = [
        "contents": NSNull(), "sublayers": NSNull(), "onOrderIn": NSNull(), "onOrderOut": NSNull(),
        "position": NSNull(), "bounds": NSNull(), "path": NSNull(), "opacity": NSNull(),
    ]

    init(_ stroke: LiveStroke) {
        self.stroke = stroke
        for layer in [root, fill, ink, done, tail] { layer.actions = Self.still }
        root.opacity = Float(stroke.opacity)
        root.allowsGroupOpacity = true
        ink.opacity = Float(stroke.style.stroke?.color.alpha ?? 1)
        ink.allowsGroupOpacity = true
        fill.fillColor = stroke.style.fill?.color?.cgColor
        fill.fillRule = stroke.style.fillRule == .evenOdd ? .evenOdd : .nonZero
        tail.edgeAntialiasingMask = []
        ink.addSublayer(done)
        ink.addSublayer(tail)
        root.addSublayer(fill)
        root.addSublayer(ink)
    }

    func remove() {
        root.removeFromSuperlayer()
        tiles = [:]
    }

    /// Catches up with the stroke. `scale` is the number of pixels per document
    /// point; when it changes everything is painted again.
    func update(scale: Double) {
        guard scale > 0 else { return }
        let widened = stroke.isVariable != variable
        variable = stroke.isVariable
        // Widths that begin to differ also round off the ends and joins.
        let reshaped = widened && stroke.style.stroke.map { $0.cap != .round || $0.join != .round } == true
        if scale != self.scale || reshaped {
            self.scale = scale
            tiles = [:]
            done.sublayers = nil
            painted = 0
        }
        updateFill()
        guard let line = stroke.style.stroke, line.width > 0 else { return }
        paintFinal(line)
        paintTail(line)
    }

    private func updateFill() {
        guard fill.fillColor != nil else { return }
        for point in stroke.points[outlined...] {
            if outline.isEmpty { outline.move(to: point.cgPoint) } else { outline.addLine(to: point.cgPoint) }
        }
        outlined = stroke.points.count
        guard stroke.points.count + stroke.predicted.count > 1, let path = outline.mutableCopy() else { return }
        for point in stroke.predicted { path.addLine(to: point.cgPoint) }
        fill.contentsScale = scale
        fill.path = path
    }

    private func paintFinal(_ line: LineStyle) {
        let count = stroke.finalCount
        guard count > painted, count > 1 else { return }
        var changed: Set<Key> = []
        var start = max(0, painted - 1)
        while start < count - 1 {
            let end = min(start + Self.run, count - 1)
            let area = bounds(start...end, line)
            let span = Double(Self.tilePixels) / scale
            for column in Int((area.minX / span).rounded(.down))...Int((area.maxX / span).rounded(.down)) {
                for row in Int((area.minY / span).rounded(.down))...Int((area.maxY / span).rounded(.down)) {
                    let key = Key(column: column, row: row)
                    guard let tile = tiles[key] ?? makeTile(key) else { continue }
                    tiles[key] = tile
                    paint(start...end, line, in: tile.context, endsStroke: false)
                    changed.insert(key)
                }
            }
            start = end
        }
        painted = count
        for key in changed {
            guard let tile = tiles[key] else { continue }
            tile.layer.contents = tile.context.makeImage()
        }
    }

    private func paintTail(_ line: LineStyle) {
        let count = stroke.points.count + stroke.predicted.count
        guard count > 1 else {
            tail.contents = nil
            return
        }
        let start = max(0, stroke.finalCount - 1)
        let area = bounds(start...(count - 1), line)
        let x = (area.minX * scale).rounded(.down), y = (area.minY * scale).rounded(.down)
        let width = Int((area.maxX * scale).rounded(.up) - x), height = Int((area.maxY * scale).rounded(.up) - y)
        let origin = Vec2(x / scale, y / scale)
        guard width > 0, height > 0, width <= 8192, height <= 8192,
              let context = context(width: width, height: height, origin: origin) else {
            tail.contents = nil
            return
        }
        var from = start
        repeat {
            let end = min(from + Self.run, count - 1)
            paint(from...end, line, in: context, endsStroke: end == count - 1)
            from = end
        } while from < count - 1
        tail.frame = CGRect(x: origin.x, y: origin.y, width: Double(width) / scale, height: Double(height) / scale)
        tail.contents = context.makeImage()
    }

    private func makeTile(_ key: Key) -> Tile? {
        let span = Double(Self.tilePixels) / scale
        let origin = Vec2(Double(key.column) * span, Double(key.row) * span)
        guard let context = context(width: Self.tilePixels, height: Self.tilePixels, origin: origin) else { return nil }
        let layer = CALayer()
        layer.actions = Self.still
        layer.frame = CGRect(x: origin.x, y: origin.y, width: span, height: span)
        layer.edgeAntialiasingMask = []
        done.addSublayer(layer)
        return Tile(context: context, layer: layer)
    }

    /// A bitmap whose user space is document space from `origin` on.
    private func context(width: Int, height: Int, origin: Vec2) -> CGContext? {
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: DisplayListRenderer.colorSpace,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
                                        | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        context.translateBy(x: 0, y: Double(height))
        context.scaleBy(x: scale, y: -scale)
        context.translateBy(x: -origin.x, y: -origin.y)
        context.setMiterLimit(LineStyle.miterLimit)
        return context
    }

    // MARK: Painting

    private func point(_ index: Int) -> Vec2 {
        index < stroke.points.count ? stroke.points[index] : stroke.predicted[index - stroke.points.count]
    }

    private func factor(_ index: Int) -> Double {
        index < stroke.factors.count ? stroke.factors[index] : stroke.predictedFactors[index - stroke.factors.count]
    }

    /// All that painting these points can reach.
    private func bounds(_ range: ClosedRange<Int>, _ line: LineStyle) -> Rect {
        var low = point(max(0, range.lowerBound - 1)), high = low
        for i in max(0, range.lowerBound - 1)...range.upperBound {
            let p = point(i)
            low = Vec2(min(low.x, p.x), min(low.y, p.y))
            high = Vec2(max(high.x, p.x), max(high.y, p.y))
        }
        let reach = variable ? 1 : line.join == .miter ? LineStyle.miterLimit : 2.0.squareRoot()
        return Rect(low, high).expanded(by: line.width / 2 * reach + 2 / scale)
    }

    /// Paints the segments between the points of `range`, joined to the one
    /// that leads up to them. The end of the line is only put on the last part.
    private func paint(_ range: ClosedRange<Int>, _ line: LineStyle, in context: CGContext, endsStroke: Bool) {
        let color = line.color.withAlpha(1).cgColor
        context.setFillColor(color)
        let first = range.lowerBound, last = range.upperBound
        // Just enough of the segment before to make the join. Painting more of
        // it again would make its edges heavier.
        var lead: Vec2?
        if first > 0 {
            let back = point(first - 1) - point(first)
            if back != .zero { lead = point(first) + back.normalized * min(back.length, 1 / scale) }
        }
        if variable {
            paintVariable(lead, range, line, in: context)
            return
        }
        let path = CGMutablePath()
        path.move(to: (lead ?? point(first)).cgPoint)
        for i in range { path.addLine(to: point(i).cgPoint) }
        context.setStrokeColor(color)
        context.setLineWidth(line.width)
        context.setLineCap(.butt)
        context.setLineJoin(line.join.cgLineJoin)
        context.addPath(path)
        context.strokePath()
        if first == 0 {
            let inward = (first...last).lazy.map { self.point($0) }.first { $0 != self.point(first) } ?? point(first)
            paintCap(at: point(first), outwards: (point(first) - inward).normalized, line, in: context)
        }
        if endsStroke {
            let inward = (first...last).reversed().lazy.map { self.point($0) }.first { $0 != self.point(last) }
                ?? point(max(0, first - 1))
            paintCap(at: point(last), outwards: (point(last) - inward).normalized, line, in: context)
        }
    }

    private func paintCap(at end: Vec2, outwards: Vec2, _ line: LineStyle, in context: CGContext) {
        let radius = line.width / 2
        switch line.cap {
        case .butt:
            return
        case .round:
            context.addEllipse(in: CGRect(x: end.x - radius, y: end.y - radius, width: line.width, height: line.width))
        case .square:
            guard outwards != .zero else { return }
            // Reaching back a little leaves no hairline where it meets the line.
            let side = Vec2(-outwards.y, outwards.x) * radius
            let back = end - outwards * (1 / scale), front = end + outwards * radius
            context.addLines(between: [back + side, front + side, front - side, back - side].map(\.cgPoint))
            context.closePath()
        }
        context.fillPath()
    }

    private func paintVariable(_ lead: Vec2?, _ range: ClosedRange<Int>, _ line: LineStyle, in context: CGContext) {
        var nodes: [BezierNode] = []
        var stops: [(distance: Double, factor: Double)] = []
        var length = 0.0
        func add(_ p: Vec2, _ factor: Double) {
            if let last = nodes.last { length += last.anchor.distance(to: p) }
            nodes.append(BezierNode(p))
            stops.append((length, factor))
        }
        if let lead { add(lead, factor(range.lowerBound)) }
        for i in range { add(point(i), factor(i)) }
        guard length > 0, let profile = WidthProfile(stops.map {
            WidthProfile.Stop($0.distance / length, $0.factor)
        }) else { return }
        let tolerance = ElementGeometry.tolerance(forScale: scale, coarse: true)
        let pieces = VariableStroke(width: line.width, profile: profile, cap: .round, tolerance: tolerance)
            .outline(of: PathData(nodes: nodes, closed: false))
        let path = CGMutablePath()
        for piece in pieces { path.add(piece) }
        context.addPath(path)
        context.fillPath(using: .winding)
    }
}
