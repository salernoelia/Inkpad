import CoreGraphics
import Foundation
import InkCoreGraphics
import InkGeometry
import InkModel

/// Draws the picture of what is being dragged, in bands side by side, since
/// it can be large and the drag waits for it.
enum LiftPicture {
    /// Bands lower than this are not worth a thread.
    private static let lowestBand = 128

    /// `bounds` are those of `elements`, in the same order.
    static func image(of elements: [Element], bounds: [Rect?], in rect: Rect, scale: Double,
                      builder: DisplayListBuilder, snapshot: RenderSnapshot) -> CGImage? {
        let width = Int((rect.width * scale).rounded())
        let height = Int((rect.height * scale).rounded())
        let bands = min(height / lowestBand, ProcessInfo.processInfo.activeProcessorCount * 2)
        guard bands > 1, width > 0, width <= 8192, height <= 8192 else {
            return snapshot.image(of: rect, scale: scale, list: builder.build(elements))
        }
        let rowBytes = (width * 4 + 63) / 64 * 64
        guard let memory = calloc(height, rowBytes) else { return nil }
        let info = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        // Safe to share: every band writes only to its own rows.
        nonisolated(unsafe) let pixels = memory
        DispatchQueue.concurrentPerform(iterations: bands) { @Sendable band in
            let top = height * band / bands, rows = height * (band + 1) / bands - top
            guard let context = CGContext(data: pixels + top * rowBytes, width: width, height: rows, bitsPerComponent: 8,
                                          bytesPerRow: rowBytes, space: DisplayListRenderer.colorSpace,
                                          bitmapInfo: info) else { return }
            let area = Rect(x: rect.minX, y: rect.minY + Double(top) / scale, width: rect.width,
                            height: Double(rows) / scale)
            context.translateBy(x: 0, y: Double(rows))
            context.scaleBy(x: scale, y: -scale)
            context.translateBy(x: -area.minX, y: -area.minY)
            var own = builder
            // Two pixels around cover antialiasing.
            let reach = area.expanded(by: 2 / scale)
            own.visible = reach
            let shown = elements.indices.filter { bounds[$0]?.intersects(reach) ?? false }.map { elements[$0] }
            DisplayListRenderer(images: snapshot.drawing.images, cache: snapshot.cache)
                .render(own.build(shown), in: context, environment: RenderEnvironment(scale: scale, fitsImagesToScale: true))
        }
        // The picture takes the memory over and frees it when it goes.
        guard let data = CFDataCreateWithBytesNoCopy(nil, memory.assumingMemoryBound(to: UInt8.self), height * rowBytes,
                                                     kCFAllocatorMalloc) else {
            free(memory)
            return nil
        }
        guard let provider = CGDataProvider(data: data) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: rowBytes,
                       space: DisplayListRenderer.colorSpace, bitmapInfo: CGBitmapInfo(rawValue: info), provider: provider,
                       decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}
