import Foundation
import InkFiles
import QuickLookThumbnailing

/// Draws the file browser icon of a drawing.
final class ThumbnailProvider: QLThumbnailProvider {
    override func provideThumbnail(for request: QLFileThumbnailRequest,
                                   _ handler: @escaping (QLThumbnailReply?, Error?) -> Void) {
        do {
            let data = try Data(contentsOf: request.fileURL)
            let maximum = request.maximumSize
            let image = try DocumentFiles.thumbnail(of: data, maxDimension: max(maximum.width, maximum.height) * request.scale)
            let ratio = min(maximum.width / Double(image.width), maximum.height / Double(image.height))
            let size = CGSize(width: Double(image.width) * ratio, height: Double(image.height) * ratio)
            handler(QLThumbnailReply(contextSize: size) { context in
                let bounds = CGRect(x: 0, y: 0, width: context.width, height: context.height)
                // Pages are white, whatever the appearance of the browser.
                context.setFillColor(gray: 1, alpha: 1)
                context.fill(bounds)
                context.draw(image, in: bounds)
                return true
            }, nil)
        } catch {
            handler(nil, error)
        }
    }
}
