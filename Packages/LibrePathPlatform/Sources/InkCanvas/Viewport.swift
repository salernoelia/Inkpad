import CoreGraphics
import InkCoreGraphics
import InkGeometry

/// Maps between the view and the document. View coordinates have y down.
public struct Viewport: Equatable, Sendable {
    public static let minimumScale = 0.05
    public static let maximumScale = 64.0

    /// View points per document point.
    public var scale: Double
    /// Where the document origin lands in the view.
    public var offset: Vec2
    public var size: Size2

    public init(scale: Double = 1, offset: Vec2 = .zero, size: Size2 = .zero) {
        self.scale = scale
        self.offset = offset
        self.size = size
    }

    public func toView(_ p: Vec2) -> Vec2 { p * scale + offset }
    public func toDocument(_ p: Vec2) -> Vec2 { (p - offset) / scale }

    public var visibleDocumentRect: Rect {
        Rect(toDocument(.zero), toDocument(Vec2(size.width, size.height)))
    }

    public var transform: CGAffineTransform {
        CGAffineTransform(a: scale, b: 0, c: 0, d: scale, tx: offset.x, ty: offset.y)
    }

    /// Zooms while keeping the document point under `anchor` where it is.
    public mutating func zoom(by factor: Double, around anchor: Vec2) {
        guard factor.isFinite, factor > 0 else { return }
        let fixed = toDocument(anchor)
        scale = min(Self.maximumScale, max(Self.minimumScale, scale * factor))
        offset = anchor - fixed * scale
    }

    /// Centres `rect` with a margin, without magnifying past `maximum`.
    public mutating func fit(_ rect: Rect, margin: Double = 40, maximum: Double = 4) {
        guard rect.width > 0, rect.height > 0, size.width > 0, size.height > 0 else { return }
        let available = Size2(max(1, size.width - margin * 2), max(1, size.height - margin * 2))
        scale = min(maximum, max(Self.minimumScale, min(available.width / rect.width, available.height / rect.height)))
        offset = Vec2(size.width, size.height) / 2 - rect.center * scale
    }

    /// Keeps at least a corner of `content` on screen.
    public mutating func constrain(to content: Rect, keeping: Double = 60) {
        guard size.width > 0, size.height > 0 else { return }
        let onScreen = Rect(toView(content.origin), toView(Vec2(content.maxX, content.maxY)))
        if onScreen.maxX < keeping { offset.x += keeping - onScreen.maxX }
        if onScreen.minX > size.width - keeping { offset.x -= onScreen.minX - (size.width - keeping) }
        if onScreen.maxY < keeping { offset.y += keeping - onScreen.maxY }
        if onScreen.minY > size.height - keeping { offset.y -= onScreen.minY - (size.height - keeping) }
    }
}
