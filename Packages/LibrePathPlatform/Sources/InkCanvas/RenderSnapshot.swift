import CoreGraphics
import InkCoreGraphics
import InkGeometry
import InkModel
import Synchronization

/// An immutable view of the drawing for background rendering. Bounds are
/// computed once and shared by all tiles.
public final class RenderSnapshot: Sendable {
    public let drawing: Drawing
    public let hidden: Set<ElementID>
    public let textEngine: any TextLayoutEngine
    public let cache: ImageCache
    private let boundsIndex = Mutex<[ElementID: Rect]?>(nil)

    /// Opacity of layers other than the active one while it is isolated.
    static let dimmedOpacity = 0.25

    public init(drawing: Drawing, hidden: Set<ElementID> = [], textEngine: any TextLayoutEngine, cache: ImageCache) {
        self.drawing = drawing
        self.hidden = hidden
        self.textEngine = textEngine
        self.cache = cache
    }

    private var geometry: ElementGeometry { ElementGeometry(drawing: drawing, textEngine: textEngine) }

    private var bounds: [ElementID: Rect] {
        boundsIndex.withLock { index in
            if let index { return index }
            var built: [ElementID: Rect] = [:]
            let geometry = self.geometry
            for layer in drawing.layers where layer.visible {
                for element in layer.elements {
                    built[element.id] = geometry.styleBounds(of: element)
                }
            }
            index = built
            return built
        }
    }

    public func displayList(covering rect: Rect) -> DisplayList {
        let bounds = self.bounds
        let builder = DisplayListBuilder(geometry: geometry, outlineMode: drawing.settings.outlineMode)
        var list = DisplayList()
        for layer in drawing.layers where layer.visible {
            let elements = layer.elements.filter {
                !hidden.contains($0.id) && (bounds[$0.id]?.intersects(rect) ?? false)
            }
            guard !elements.isEmpty else { continue }
            let dimmed = drawing.settings.isolateActiveLayer && layer.id != drawing.activeLayerID
            var shown = layer
            if dimmed { shown.opacity = layer.opacity * Self.dimmedOpacity }
            builder.append(layer: shown, elements: elements, to: &list)
        }
        return list
    }

    /// Renders `rect` of the document with `scale` pixels per point.
    public func image(of rect: Rect, scale: Double) -> CGImage? {
        image(of: rect, scale: scale, list: displayList(covering: rect))
    }

    public func image(of rect: Rect, scale: Double, list: DisplayList) -> CGImage? {
        let width = Int((rect.width * scale).rounded())
        let height = Int((rect.height * scale).rounded())
        guard width > 0, height > 0, width <= 8192, height <= 8192,
              let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: DisplayListRenderer.colorSpace,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
                                    | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        ctx.translateBy(x: 0, y: Double(height))
        ctx.scaleBy(x: scale, y: -scale)
        ctx.translateBy(x: -rect.minX, y: -rect.minY)
        DisplayListRenderer(images: drawing.images, cache: cache)
            .render(list, in: ctx, environment: RenderEnvironment(scale: scale, fitsImagesToScale: true))
        return ctx.makeImage()
    }
}
