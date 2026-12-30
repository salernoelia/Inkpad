import Foundation
import InkGeometry
import Synchronization

/// Turns images into shapes. The steps before the outlines are kept, so that a change to a later
/// setting does not start from the beginning.
public actor Tracer {
    private var image: PixelBuffer?
    private var labels: (key: LabelKey, value: Labels)?
    private var cleaned: (key: CleanKey, value: Labels)?

    private struct LabelKey: Hashable {
        var colors: Int?
        var ignoresWhite, isMonochrome, denoises: Bool
    }

    private struct CleanKey: Hashable {
        var labels: LabelKey
        var specks: Double
    }

    public init() {}

    /// Nil when the task was cancelled or there is nothing to see in the image.
    public func trace(_ image: PixelBuffer, _ options: TraceOptions) -> TraceResult? {
        if image != self.image {
            self.image = image
            labels = nil
            cleaned = nil
        }
        let isCancelled = { Task.isCancelled }
        guard !isCancelled(), image.width > 0, image.height > 0 else { return nil }
        let unit = Self.unit(image)
        let key = LabelKey(colors: options.colors, ignoresWhite: options.ignoresWhite,
                           isMonochrome: options.isMonochrome, denoises: options.denoises)
        if labels?.key != key {
            guard let value = Quantizer(options: options, isCancelled: isCancelled).labels(image) else { return nil }
            labels = (key, value)
        }
        let cleanKey = CleanKey(labels: key, specks: options.specks)
        if cleaned?.key != cleanKey {
            cleaned = (cleanKey, labels!.value.withoutSpecks(options.specks * unit * unit))
        }
        guard !isCancelled() else { return nil }
        return Self.outline(image, cleaned!.value, options, unit: unit, isCancelled: isCancelled)
    }

    private static func unit(_ image: PixelBuffer) -> Double { max(1, Double(max(image.width, image.height)) / 1000) }

    private static func outline(_ image: PixelBuffer, _ labels: Labels, _ options: TraceOptions, unit: Double,
                                isCancelled: () -> Bool) -> TraceResult? {
        // The colour covering most goes to the back, so that what stands out lies on top.
        var sizes = [Int](repeating: 0, count: labels.palette.count)
        for label in labels.pixels where label >= 0 { sizes[Int(label)] += 1 }
        let order = sizes.indices.filter { sizes[$0] > 0 }.sorted { (-sizes[$0], $0) < (-sizes[$1], $1) }
        guard !order.isEmpty else { return nil }
        var rank = [Int32](repeating: -1, count: sizes.count)
        for (k, label) in order.enumerated() { rank[label] = Int32(k) }
        let ranks = labels.pixels.map { $0 < 0 ? Int32(-1) : rank[Int($0)] }

        let rough = 1 - min(100, max(0, options.detail)) / 100
        var outliner = Outliner(width: labels.width, height: labels.height, map: ranks, image: image, colors: ranks, shares: true,
                                tolerance: (0.4 + 2.4 * rough * rough) * unit,
                                smoothness: options.smoothness, unit: unit)
        var result = TraceResult(layers: [], size: Size2(Double(labels.width), Double(labels.height)))
        if options.abuts {
            guard let outlines = outliner.outlines(isCancelled: isCancelled) else { return nil }
            for (k, label) in order.enumerated() {
                result.layers.append(.init(color: labels.palette[label].color, contours: outlines[Int32(k)] ?? []))
            }
        } else {
            outliner.shares = false
            let reach = Int((outliner.tolerance * 2).rounded(.up)) + 2
            // The colours do not depend on each other, so they are walked side by side. Only a few at
            // once: each takes a map as large as the image.
            let base = outliner
            let lanes = min(order.count, 6, ProcessInfo.processInfo.activeProcessorCount)
            let walked = Mutex([[PathData]](repeating: [], count: order.count))
            DispatchQueue.concurrentPerform(iterations: lanes) { @Sendable lane in
                var outliner = base
                for k in stride(from: lane, to: order.count, by: lanes) {
                    let (map, hidden) = spread(ranks, Int32(k), labels.width, labels.height, by: reach)
                    outliner.map = map
                    outliner.hidden = hidden
                    let contours = outliner.outlines(isCancelled: { false })?[0] ?? []
                    walked.withLock { $0[k] = contours }
                }
            }
            // The other threads cannot see that the task was cancelled.
            guard !isCancelled() else { return nil }
            for (label, contours) in zip(order, walked.withLock({ $0 })) {
                result.layers.append(.init(color: labels.palette[label].color, contours: contours))
            }
        }
        result.layers.removeAll { $0.contours.isEmpty }
        return result.layers.isEmpty ? nil : result
    }

    /// The pixels of one colour and a strip beyond them under the colours above it. Where two shapes
    /// only met, the page would shine through between them.
    private static func spread(_ ranks: [Int32], _ own: Int32, _ width: Int, _ height: Int,
                               by reach: Int) -> (map: [Int32], hidden: [Bool]) {
        var map = [Int32](repeating: -1, count: ranks.count)
        var hidden = [Bool](repeating: false, count: ranks.count)
        /// Next to a colour further back the strip would show at the edge of the one covering it.
        func isCovered(_ i: Int) -> Bool {
            guard ranks[i] > own else { return false }
            let x = i % width, y = i / width
            for dy in -1...1 {
                for dx in -1...1 where x + dx >= 0 && x + dx < width && y + dy >= 0 && y + dy < height {
                    if ranks[i + dy * width + dx] < own { return false }
                }
            }
            return true
        }
        var front: [Int] = []
        for i in ranks.indices where ranks[i] == own {
            map[i] = 0
            front.append(i)
        }
        for _ in 0..<reach where !front.isEmpty {
            var next: [Int] = []
            for i in front {
                let x = i % width
                for n in [x > 0 ? i - 1 : -1, x < width - 1 ? i + 1 : -1, i - width, i + width]
                where n >= 0 && n < ranks.count && map[n] < 0 && isCovered(n) {
                    map[n] = 0
                    hidden[n] = true
                    next.append(n)
                }
            }
            front = next
        }
        return (map, hidden)
    }
}
