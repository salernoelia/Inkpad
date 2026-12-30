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
    public let areaEngine: any PathBooleanEngine
    public let cache: ImageCache
    /// An object with effects whose own outlines are being edited.
    public let source: ElementID?
    private let boundsIndex = Mutex<BoundsIndex?>(nil)

    private struct BoundsIndex {
        var elements: [ElementID: Rect] = [:]
        var all: Rect?
    }

    /// Opacity of layers other than the active one while it is isolated, and of what is around
    /// a focused group.
    static let dimmedOpacity = 0.25

    public init(drawing: Drawing, hidden: Set<ElementID> = [], textEngine: any TextLayoutEngine,
                areaEngine: any PathBooleanEngine = CGPathBooleanEngine(), source: ElementID? = nil, focus: ElementID? = nil, cache: ImageCache) {
        if let focus {
            var dimmed = drawing
            for i in dimmed.layers.indices {
                dimmed.layers[i].elements = dimmed.layers[i].elements.map { $0.dimmed(around: focus) }
            }
            self.drawing = dimmed
        } else {
            self.drawing = drawing
        }
        self.hidden = hidden
        self.textEngine = textEngine
        self.areaEngine = areaEngine
        self.cache = cache
        self.source = source
    }

    private var geometry: ElementGeometry {
        var result = ElementGeometry(drawing: drawing, textEngine: textEngine, areaEngine: areaEngine)
        result.source = source
        return result
    }

    private var index: BoundsIndex {
        boundsIndex.withLock { index in
            if let index { return index }
            var built = BoundsIndex()
            let geometry = self.geometry
            for layer in drawing.workingLayers where layer.visible {
                for element in layer.elements {
                    guard let bounds = geometry.styleBounds(of: element) else { continue }
                    built.elements[element.id] = bounds
                    built.all = built.all?.union(bounds) ?? bounds
                }
            }
            index = built
            return built
        }
    }

    private var bounds: [ElementID: Rect] { index.elements }

    /// All that is painted, which may reach far beyond the page.
    var paintedBounds: Rect? { index.all }

    /// `scale` is the number of pixels per point the list will be drawn with.
    public func displayList(covering rect: Rect, scale: Double = 1) -> DisplayList {
        let bounds = self.bounds
        var geometry = self.geometry
        geometry.tolerance = ElementGeometry.tolerance(forScale: scale)
        var builder = DisplayListBuilder(geometry: geometry, outlineMode: drawing.settings.outlineMode)
        // Two pixels around cover antialiasing and the rounding of the image size.
        builder.visible = rect.expanded(by: 2 / scale)
        var list = DisplayList()
        for layer in drawing.workingLayers where layer.visible {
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
        image(of: rect, scale: scale, list: displayList(covering: rect, scale: scale))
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

extension Element {
    /// The element with everything faint that is not part of the focused group.
    func dimmed(around focus: ElementID) -> Element {
        if let result = lit(focus) { return result }
        var result = self
        result.opacity *= RenderSnapshot.dimmedOpacity
        return result
    }

    /// Nil when the group is not in here.
    private func lit(_ focus: ElementID) -> Element? {
        if id == focus { return self }
        guard var children, let index = children.indices.first(where: { children[$0].lit(focus) != nil }) else { return nil }
        for i in children.indices {
            if i == index { children[i] = children[i].lit(focus) ?? children[i] } else { children[i].opacity *= RenderSnapshot.dimmedOpacity }
        }
        var result = self
        result.setChildren(children)
        return result
    }
}
