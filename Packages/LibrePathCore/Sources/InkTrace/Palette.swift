import Foundation

/// A colour whose distance to another is about how different the two look.
struct Lab: Hashable, Sendable {
    var l, a, b: Double

    static func + (x: Lab, y: Lab) -> Lab { Lab(l: x.l + y.l, a: x.a + y.a, b: x.b + y.b) }
    static func - (x: Lab, y: Lab) -> Lab { Lab(l: x.l - y.l, a: x.a - y.a, b: x.b - y.b) }
    static func * (x: Lab, s: Double) -> Lab { Lab(l: x.l * s, a: x.a * s, b: x.b * s) }
    func dot(_ y: Lab) -> Double { l * y.l + a * y.a + b * y.b }
    var squared: Double { dot(self) }

    /// White and what a scan makes of paper.
    var isWhite: Bool { l > 0.93 && a * a + b * b < 0.0012 }

    init(l: Double, a: Double, b: Double) { (self.l, self.a, self.b) = (l, a, b) }

    /// From linear light, after Björn Ottosson's OKLab.
    init(red r: Double, green g: Double, blue bl: Double) {
        let x = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * bl)
        let y = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * bl)
        let z = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * bl)
        l = 0.2104542553 * x + 0.7936177850 * y - 0.0040720468 * z
        a = 1.9779984951 * x - 2.4285922050 * y + 0.4505937099 * z
        b = 0.0259040371 * x + 0.7827717662 * y - 0.8086757660 * z
    }

    var color: TraceColor {
        let x = pow(l + 0.3963377774 * a + 0.2158037573 * b, 3)
        let y = pow(l - 0.1055613458 * a - 0.0638541728 * b, 3)
        let z = pow(l - 0.0894841775 * a - 1.2914855480 * b, 3)
        func encoded(_ v: Double) -> Double {
            let v = min(1, max(0, v))
            let e = v <= 0.0031308 ? v * 12.92 : 1.055 * pow(v, 1 / 2.4) - 0.055
            return (e * 255).rounded() / 255
        }
        return TraceColor(red: encoded(4.0767416621 * x - 3.3077115913 * y + 0.2309699292 * z),
                          green: encoded(-1.2684380046 * x + 2.6097574011 * y - 0.3413193965 * z),
                          blue: encoded(-0.0041960863 * x - 0.7034186147 * y + 1.7076147010 * z))
    }

    static let linear: [Double] = (0..<256).map {
        let v = Double($0) / 255
        return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
    }
}

/// An image in a few colours.
struct Labels: Sendable {
    /// Stands for pixels that are see-through or left out.
    static let none: Int32 = -1

    var width: Int
    var height: Int
    var pixels: [Int32]
    var palette: [Lab]
}

/// Finds the few colours that show an image best and gives every pixel one of them.
struct Quantizer {
    private static let bins = 32 * 32 * 32
    /// Differences between neighbours beyond this are edges rather than shading.
    private static let edge = 0.12

    let options: TraceOptions
    let isCancelled: () -> Bool

    func labels(_ image: PixelBuffer) -> Labels? {
        let source = options.denoises ? Self.median(image) : image
        let count = image.width * image.height

        // Colours are handled in bins of similar ones, each with its true mean.
        var bin = [Int32](repeating: -1, count: count)
        var sums = [Lab](repeating: Lab(l: 0, a: 0, b: 0), count: Self.bins)
        var sizes = [Double](repeating: 0, count: Self.bins)
        source.rgba.withUnsafeBufferPointer { rgba in
            for i in 0..<count where rgba[i * 4 + 3] >= 128 {
                let r = Int(rgba[i * 4]), g = Int(rgba[i * 4 + 1]), b = Int(rgba[i * 4 + 2])
                let index = (r >> 3) << 10 | (g >> 3) << 5 | b >> 3
                bin[i] = Int32(index)
                sums[index] = sums[index] + Lab(red: Lab.linear[r], green: Lab.linear[g], blue: Lab.linear[b])
                sizes[index] += 1
            }
        }
        guard !isCancelled() else { return nil }
        let means = zip(sums, sizes).map { $1 > 0 ? $0 * (1 / $1) : $0 }

        // The in-between colours of soft edges are no colours of the image.
        let blended = blends(bin, means, image.width, image.height)
        var weights = [Double](repeating: 0, count: Self.bins)
        for i in 0..<count where bin[i] >= 0 && !blended[i] { weights[Int(bin[i])] += 1 }
        if !weights.contains(where: { $0 > 0 }) { weights = sizes }
        guard !isCancelled() else { return nil }

        let used = weights.indices.filter { weights[$0] > 0 }
        var palette = Self.palette(used.map { (means[$0], weights[$0]) }, count: options.colors)
        let nearest = sizes.indices.map { sizes[$0] > 0 ? Int32(Self.nearest(means[$0], palette)) : Labels.none }
        var pixels = [Int32](repeating: Labels.none, count: count)
        for i in 0..<count where bin[i] >= 0 && !blended[i] { pixels[i] = nearest[Int(bin[i])] }
        settle(&pixels, bin, blended, means, palette, nearest, image.width, image.height)
        guard !isCancelled() else { return nil }

        if options.isMonochrome, palette.count > 1 {
            let dark = palette.indices.min { palette[$0].l < palette[$1].l }!
            palette = palette.indices.map { Lab(l: $0 == dark ? 0 : 1, a: 0, b: 0) }
        }
        if options.ignoresWhite {
            let white = palette.map(\.isWhite)
            for i in 0..<count where pixels[i] >= 0 && white[Int(pixels[i])] { pixels[i] = Labels.none }
        }
        return Labels(width: image.width, height: image.height, pixels: pixels, palette: palette)
    }

    // MARK: Soft edges

    private static let around = [(1, 0), (0, 1), (1, 1), (1, -1)]

    /// Pixels whose colour lies between those on either side of them.
    private func blends(_ bin: [Int32], _ means: [Lab], _ width: Int, _ height: Int) -> [Bool] {
        var result = [Bool](repeating: false, count: bin.count)
        guard width > 2, height > 2 else { return result }
        for y in 1..<(height - 1) {
            for x in 1..<(width - 1) {
                let i = y * width + x
                guard bin[i] >= 0 else { continue }
                for (dx, dy) in Self.around {
                    let before = bin[i - dy * width - dx], after = bin[i + dy * width + dx]
                    guard before >= 0, after >= 0, before != after, bin[i] != before, bin[i] != after else { continue }
                    let a = means[Int(before)], span = means[Int(after)] - a
                    let length = span.squared
                    guard length > Self.edge * Self.edge else { continue }
                    let own = means[Int(bin[i])] - a
                    let t = own.dot(span) / length
                    if t > 0.08, t < 0.92, (own - span * t).squared < 0.09 * length {
                        result[i] = true
                        break
                    }
                }
            }
        }
        return result
    }

    /// Gives the pixels of soft edges the closer one of the colours next to them.
    private func settle(_ pixels: inout [Int32], _ bin: [Int32], _ blended: [Bool], _ means: [Lab], _ palette: [Lab],
                        _ nearest: [Int32], _ width: Int, _ height: Int) {
        var open = blended.indices.filter { blended[$0] }
        for _ in 0..<6 where !open.isEmpty {
            var next: [(Int, Int32)] = []
            var left: [Int] = []
            for i in open {
                var best: (distance: Double, label: Int32)?
                for dy in -1...1 {
                    for dx in -1...1 {
                        let label = pixels[i + dy * width + dx]
                        guard label >= 0 else { continue }
                        let distance = (palette[Int(label)] - means[Int(bin[i])]).squared
                        if distance < best?.distance ?? .infinity { best = (distance, label) }
                    }
                }
                if let best { next.append((i, best.label)) } else { left.append(i) }
            }
            for (i, label) in next { pixels[i] = label }
            open = left
        }
        for i in open { pixels[i] = nearest[Int(bin[i])] }
    }

    // MARK: Colours

    static func nearest(_ color: Lab, _ palette: [Lab]) -> Int {
        var best = (index: 0, distance: Double.infinity)
        for (index, other) in palette.enumerated() {
            let distance = (other - color).squared
            if distance < best.distance { best = (index, distance) }
        }
        return best.index
    }

    /// Without a count, colours are added until more would hardly show. Nothing here is random, so
    /// that the same image always gives the same shapes.
    static func palette(_ colors: [(color: Lab, weight: Double)], count: Int?) -> [Lab] {
        guard let first = colors.max(by: { $0.weight < $1.weight }) else { return [] }
        let total = colors.reduce(0) { $0 + $1.weight }
        var palette = [first.color]
        let limit = min(count ?? 12, colors.count)
        while palette.count < limit {
            var worst = (index: -1, value: 0.0)
            var error = 0.0
            for (index, item) in colors.enumerated() {
                let distance = (palette[nearest(item.color, palette)] - item.color).squared
                error += distance * item.weight
                // Weighed by its root, so that a small spot of a bright colour is not overlooked.
                let value = distance * item.weight.squareRoot()
                if value > worst.value { worst = (index, value) }
            }
            guard worst.index >= 0 else { break }
            if count == nil, palette.count > 1, error / total < 0.0012 {
                // A thin line of another colour hardly counts among the pixels, but everyone sees it.
                let item = colors[worst.index]
                if item.weight / total < 0.0003 || (palette[nearest(item.color, palette)] - item.color).squared < 0.01 { break }
            }
            palette.append(colors[worst.index].color)
            palette = refined(palette, colors)
        }
        // Two colours nobody can tell apart are one.
        var distinct: [Lab] = []
        for color in palette where !distinct.contains(where: { ($0 - color).squared < 0.0004 }) { distinct.append(color) }
        return distinct
    }

    private static func refined(_ palette: [Lab], _ colors: [(color: Lab, weight: Double)]) -> [Lab] {
        var palette = palette
        for _ in 0..<8 {
            var sums = palette.map { _ in (color: Lab(l: 0, a: 0, b: 0), weight: 0.0) }
            for item in colors {
                let index = nearest(item.color, palette)
                sums[index].color = sums[index].color + item.color * item.weight
                sums[index].weight += item.weight
            }
            let next = zip(sums, palette).map { $0.weight > 0 ? $0.color * (1 / $0.weight) : $1 }
            let moved = zip(next, palette).contains { ($0 - $1).squared > 1e-7 }
            palette = next
            if !moved { break }
        }
        return palette
    }

    /// Every channel takes the middle one of the nine values around it.
    private static func median(_ image: PixelBuffer) -> PixelBuffer {
        var result = image
        let width = image.width, height = image.height
        guard width > 2, height > 2 else { return image }
        image.rgba.withUnsafeBufferPointer { from in
            result.rgba.withUnsafeMutableBufferPointer { to in
                withUnsafeTemporaryAllocation(of: UInt8.self, capacity: 9) { window in
                    for y in 1..<(height - 1) {
                        for x in 1..<(width - 1) {
                            for channel in 0..<3 {
                                var n = 0
                                for dy in -1...1 {
                                    for dx in -1...1 {
                                        let value = from[((y + dy) * width + x + dx) * 4 + channel]
                                        var k = n
                                        while k > 0, window[k - 1] > value {
                                            window[k] = window[k - 1]
                                            k -= 1
                                        }
                                        window[k] = value
                                        n += 1
                                    }
                                }
                                to[(y * width + x) * 4 + channel] = window[4]
                            }
                        }
                    }
                }
            }
        }
        return result
    }
}
