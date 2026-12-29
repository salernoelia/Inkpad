import CoreGraphics
import Foundation
import ImageIO
import InkGeometry
import InkModel
import Synchronization

/// Decoded images, shared by tile rendering threads and exporters.
public final class ImageCache: Sendable {
    private struct Key: Hashable {
        var id: ImageID
        var maxPixel: Int
    }

    private let storage = Mutex<[Key: CGImage]>([:])
    /// Tiles drawn in parallel would otherwise each decode the same photo.
    private let decoding = Mutex<Void>(())

    public init() {}

    /// `maxPixel` of zero decodes at full size; thumbnails pass a limit.
    public func image(_ id: ImageID, asset: ImageAsset, maxPixel: Int = 0) -> CGImage? {
        let key = Key(id: id, maxPixel: maxPixel)
        if let hit = storage.withLock({ $0[key] }) { return hit }
        return decoding.withLock { _ in decode(key, asset: asset) }
    }

    private func decode(_ key: Key, asset: ImageAsset) -> CGImage? {
        if let hit = storage.withLock({ $0[key] }) { return hit }
        let maxPixel = key.maxPixel
        guard let source = CGImageSourceCreateWithData(asset.data as CFData, nil) else { return nil }
        let longest = Int(max(asset.pixelSize.width, asset.pixelSize.height))
        // Going through the thumbnail call applies the EXIF orientation.
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel > 0 ? min(maxPixel, longest) : longest,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        storage.withLock { $0[key] = image }
        return image
    }

    public func removeAll() {
        storage.withLock { $0.removeAll() }
    }
}
