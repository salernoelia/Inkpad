import CoreGraphics
import Foundation
import InkCoreGraphics
import InkGeometry

/// Reads two turning fingers as a turn of the canvas.
public struct Twist: Sendable {
    /// Less than this is the wobble of a pinch or a pan.
    public static let slack = Double.pi / 18
    /// Fingers closer than this swing through large angles with hardly a move.
    public static let minimumSpread = 120.0

    private var last = 0.0
    private var total = 0.0
    private var taken: Double?

    public init() {}

    /// `turned` is how far the fingers have turned since they came down and
    /// `spread` how far apart they are. Gives how far to turn the canvas, or
    /// nil while this is not yet a turn.
    public mutating func turn(to turned: Double, spread: Double) -> Double? {
        let step = (turned - last).remainder(dividingBy: 2 * .pi)
        last = turned
        if spread >= Self.minimumSpread { total += step }
        if taken == nil, abs(total) > Self.slack { taken = total < 0 ? -Self.slack : Self.slack }
        return taken.map { total - $0 }
    }
}

/// How much of a view is taken up along its edges.
public struct ViewInsets: Equatable, Sendable {
    public var top, leading, bottom, trailing: Double

    public init(top: Double = 0, leading: Double = 0, bottom: Double = 0, trailing: Double = 0) {
        self.top = top
        self.leading = leading
        self.bottom = bottom
        self.trailing = trailing
    }
}

/// Maps between the view and the document. View coordinates have y down.
public struct Viewport: Equatable, Sendable {
    public static let minimumScale = 0.05
    public static let maximumScale = 64.0

    /// View points per document point.
    public var scale: Double
    /// Where the document origin lands in the view.
    public var offset: Vec2
    /// How far the canvas is turned, in radians, clockwise on screen.
    public var rotation: Double = 0
    public var size: Size2

    public init(scale: Double = 1, offset: Vec2 = .zero, size: Size2 = .zero) {
        self.scale = scale
        self.offset = offset
        self.size = size
    }

    public func toView(_ p: Vec2) -> Vec2 { Self.turned(p * scale, by: rotation) + offset }
    public func toDocument(_ p: Vec2) -> Vec2 { Self.turned(p - offset, by: -rotation) / scale }

    /// The part of the document the view can show, as an upright rectangle.
    public var visibleDocumentRect: Rect {
        Self.bounds(of: Rect(origin: .zero, size: size), mappedBy: toDocument)
    }

    public var transform: CGAffineTransform {
        let x = Self.turned(Vec2(scale, 0), by: rotation)
        return CGAffineTransform(a: x.x, b: x.y, c: -x.y, d: x.x, tx: offset.x, ty: offset.y)
    }

    private static func turned(_ p: Vec2, by angle: Double) -> Vec2 {
        guard angle != 0 else { return p }
        let (sine, cosine) = (sin(angle), cos(angle))
        return Vec2(p.x * cosine - p.y * sine, p.x * sine + p.y * cosine)
    }

    private static func bounds(of rect: Rect, mappedBy map: (Vec2) -> Vec2) -> Rect {
        let corners = [rect.origin, Vec2(rect.maxX, rect.minY), Vec2(rect.maxX, rect.maxY), Vec2(rect.minX, rect.maxY)]
            .map(map)
        let xs = corners.map(\.x), ys = corners.map(\.y)
        return Rect(Vec2(xs.min()!, ys.min()!), Vec2(xs.max()!, ys.max()!))
    }

    /// Turns to `angle` while keeping the document point under `anchor` where it is.
    public mutating func rotate(to angle: Double, around anchor: Vec2) {
        guard angle.isFinite else { return }
        let fixed = toDocument(anchor)
        rotation = angle.remainder(dividingBy: 2 * .pi)
        offset += anchor - toView(fixed)
    }

    /// Pulls an angle that is nearly square onto the quarter turn.
    public static func snapped(_ angle: Double) -> Double {
        let quarter = Double.pi / 2
        let nearest = (angle / quarter).rounded() * quarter
        return abs(angle - nearest) < .pi / 36 ? nearest : angle
    }

    /// Zooms while keeping the document point under `anchor` where it is.
    public mutating func zoom(by factor: Double, around anchor: Vec2) {
        guard factor.isFinite, factor > 0 else { return }
        let fixed = toDocument(anchor)
        scale = min(Self.maximumScale, max(Self.minimumScale, scale * factor))
        offset += anchor - toView(fixed)
    }

    /// Centres `rect` upright with a margin, without magnifying past `maximum`.
    public mutating func fit(_ rect: Rect, margin: Double = 40, insets: ViewInsets = ViewInsets(), maximum: Double = 4) {
        guard rect.width > 0, rect.height > 0, size.width > 0, size.height > 0 else { return }
        let clear = Rect(x: insets.leading, y: insets.top, width: max(1, size.width - insets.leading - insets.trailing),
                         height: max(1, size.height - insets.top - insets.bottom))
        let available = Size2(max(1, clear.width - margin * 2), max(1, clear.height - margin * 2))
        scale = min(maximum, max(Self.minimumScale, min(available.width / rect.width, available.height / rect.height)))
        rotation = 0
        offset = clear.center - rect.center * scale
    }

    /// Keeps at least a corner of `content` on screen.
    public mutating func constrain(to content: Rect, keeping: Double = 60) {
        guard size.width > 0, size.height > 0 else { return }
        let onScreen = Self.bounds(of: content, mappedBy: toView)
        if onScreen.maxX < keeping { offset.x += keeping - onScreen.maxX }
        if onScreen.minX > size.width - keeping { offset.x -= onScreen.minX - (size.width - keeping) }
        if onScreen.maxY < keeping { offset.y += keeping - onScreen.maxY }
        if onScreen.minY > size.height - keeping { offset.y -= onScreen.minY - (size.height - keeping) }
    }
}
