import CoreGraphics
import InkModel
import InkTrace

extension PixelBuffer {
    /// The pixels of an image, shrunk to at most `maxPixel` along its longer side.
    public init?(_ asset: ImageAsset, maxPixel: Int) {
        guard let image = ImageCache().image(ImageID(sha256: ""), asset: asset, maxPixel: maxPixel) else { return nil }
        self.init(image)
    }

    public init?(_ image: CGImage) {
        let width = image.width, height = image.height
        guard width > 0, height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width * 4, space: space,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            // Graphics contexts multiply colours by their alpha; at soft edges that would darken them.
            for i in stride(from: 0, to: buffer.count, by: 4) where buffer[i + 3] != 255 && buffer[i + 3] != 0 {
                let alpha = Int(buffer[i + 3])
                for k in 0..<3 { buffer[i + k] = UInt8(min(255, (Int(buffer[i + k]) * 255 + alpha / 2) / alpha)) }
            }
            return true
        }
        guard drawn else { return nil }
        self.init(width: width, height: height, rgba: bytes)
    }
}
