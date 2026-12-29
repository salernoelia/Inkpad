import CoreGraphics
import Foundation
import ImageIO
import InkGeometry
import InkModel
import UniformTypeIdentifiers

public enum ExportError: Error {
    case cannotCreateContext
    case cannotEncode
}

/// Bitmap and PDF output. Uses the same renderer as the screen.
public struct DrawingExporter: Sendable {
    public var textEngine: any TextLayoutEngine
    public var cache: ImageCache

    public static let maximumBitmapArea = 4096.0 * 4096.0

    public init(textEngine: any TextLayoutEngine = CoreTextLayoutEngine(), cache: ImageCache = ImageCache()) {
        self.textEngine = textEngine
        self.cache = cache
    }

    private func geometry(_ drawing: Drawing, tolerance: Double = ElementGeometry.standardTolerance) -> ElementGeometry {
        var geometry = ElementGeometry(drawing: drawing, textEngine: textEngine, areaEngine: CGPathBooleanEngine())
        geometry.tolerance = tolerance
        return geometry
    }

    private func builder(_ drawing: Drawing, tolerance: Double) -> DisplayListBuilder {
        DisplayListBuilder(geometry: geometry(drawing, tolerance: tolerance))
    }

    /// The area an export covers: the whole page for pixel documents, otherwise
    /// the painted content clipped to the page.
    public func contentBounds(_ drawing: Drawing) -> Rect {
        if drawing.settings.units == .pixels { return drawing.bounds }
        let geometry = self.geometry(drawing)
        let painted = Rect.union(drawing.layers.filter(\.visible).flatMap(\.elements).map { geometry.styleBounds(of: $0) })
        return painted?.intersection(drawing.bounds) ?? drawing.bounds
    }

    /// Renders `region` of the drawing into a bitmap.
    public func image(_ drawing: Drawing, region: Rect? = nil, scale: Double, background: InkColor? = nil,
                      maxImagePixel: Int = 0) throws -> CGImage {
        let region = region ?? drawing.bounds
        var scale = scale
        let area = region.width * region.height * scale * scale
        if area > Self.maximumBitmapArea { scale *= (Self.maximumBitmapArea / area).squareRoot() }
        let width = max(1, Int((region.width * scale).rounded()))
        let height = max(1, Int((region.height * scale).rounded()))
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: DisplayListRenderer.colorSpace,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw ExportError.cannotCreateContext
        }
        if let background {
            ctx.setFillColor(background.cgColor)
            ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
        ctx.translateBy(x: 0, y: Double(height))
        ctx.scaleBy(x: scale, y: -scale)
        ctx.translateBy(x: -region.minX, y: -region.minY)
        DisplayListRenderer(images: drawing.images, cache: cache)
            .render(builder(drawing, tolerance: ElementGeometry.tolerance(forScale: scale)).build(drawing, clip: region), in: ctx,
                    environment: RenderEnvironment(scale: scale, maxImagePixel: maxImagePixel))
        guard let image = ctx.makeImage() else { throw ExportError.cannotCreateContext }
        return image
    }

    /// With `trim` the picture is cut to the painted content, otherwise it is
    /// the whole page.
    public func png(_ drawing: Drawing, scale: Double = 2, background: InkColor? = nil, trim: Bool = true) throws -> Data {
        try Self.encode(image(drawing, region: trim ? contentBounds(drawing) : drawing.bounds, scale: scale,
                              background: background), type: .png)
    }

    public func jpeg(_ drawing: Drawing, scale: Double = 2, quality: Double = 0.9, trim: Bool = true) throws -> Data {
        try Self.encode(image(drawing, region: trim ? contentBounds(drawing) : drawing.bounds, scale: scale,
                              background: .white), type: .jpeg, quality: quality)
    }

    /// A preview of the whole page on white, longest side `maxDimension` pixels.
    public func thumbnail(_ drawing: Drawing, maxDimension: Double = 512) throws -> CGImage {
        let scale = maxDimension / max(drawing.size.width, drawing.size.height)
        return try image(drawing, scale: scale, background: .white, maxImagePixel: Int(maxDimension))
    }

    public func pdf(_ drawing: Drawing) throws -> Data {
        let data = NSMutableData()
        var box = CGRect(origin: .zero, size: drawing.size.cgSize)
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let ctx = CGContext(consumer: consumer, mediaBox: &box, nil) else {
            throw ExportError.cannotCreateContext
        }
        ctx.beginPDFPage(nil)
        ctx.translateBy(x: 0, y: drawing.size.height)
        ctx.scaleBy(x: 1, y: -1)
        DisplayListRenderer(images: drawing.images, cache: cache)
            .render(builder(drawing, tolerance: ElementGeometry.fineTolerance).build(drawing), in: ctx, environment: RenderEnvironment(scale: 1))
        ctx.endPDFPage()
        ctx.closePDF()
        return data as Data
    }

    public static func encode(_ image: CGImage, type: UTType, quality: Double = 0.9) throws -> Data {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data as CFMutableData, type.identifier as CFString, 1, nil) else {
            throw ExportError.cannotEncode
        }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw ExportError.cannotEncode }
        return data as Data
    }
}

extension ImageAsset {
    /// Wraps encoded image bytes, reading size and type from the data itself.
    public init?(encoded data: Data) {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Double,
              let height = properties[kCGImagePropertyPixelHeight] as? Double,
              width > 0, height > 0 else { return nil }
        let orientation = properties[kCGImagePropertyOrientation] as? Int ?? 1
        let type = CGImageSourceGetType(source).flatMap { UTType($0 as String) }
        self.init(data: data, pixelSize: orientation >= 5 ? Size2(height, width) : Size2(width, height),
                  mimeType: type?.preferredMIMEType ?? "image/png")
    }
}
