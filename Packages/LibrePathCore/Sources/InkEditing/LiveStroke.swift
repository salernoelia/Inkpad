import Foundation
import InkGeometry
import InkModel

/// A freehand stroke while it is being drawn, told in a way that a view can
/// add to instead of drawing the whole line again with every sample.
///
/// The first `finalCount` points keep their place and width, so they can be
/// painted once. What follows, and the predicted points, may still change.
@MainActor
public final class LiveStroke {
    /// How the finished line will look, before widths from pressure or speed.
    public let style: Style
    public let opacity: Double
    /// The points recorded so far, in document coordinates.
    public private(set) var points: [Vec2] = []
    /// The width at each point as a share of the stroke's width. Empty for a
    /// line that cannot change its width.
    public private(set) var factors: [Double] = []
    public private(set) var finalCount = 0
    /// Points the pointer is expected to reach next, with their widths.
    public private(set) var predicted: [Vec2] = []
    public private(set) var predictedFactors: [Double] = []
    /// Whether the width has been seen to differ from the plain stroke's, which
    /// gives the line round ends and joins.
    public private(set) var isVariable = false
    /// Set once the pointer has lifted; the drawing has the line from then on.
    public private(set) var hasEnded = false

    /// A pressure still not made good after this many further samples is
    /// taken as it is, so that one lost estimate does not hold up the rest.
    static let patience = 60

    private let widths: StrokeWidths?
    private var samples: [StrokeSample] = []
    private var distances: [Double] = []
    private var raw: [Double] = []
    /// The first sample of the window around the first one that is not final.
    private var low = 0
    /// How many samples from the start have the value they will keep.
    private var settled = 0

    init(style: Style, opacity: Double, widths: StrokeWidths?, samples: [StrokeSample]) {
        self.style = style
        self.opacity = opacity
        self.widths = widths
        for sample in samples { add(sample) }
        update()
    }

    func append(_ sample: StrokeSample) {
        forgetPrediction()
        add(sample)
        update()
    }

    /// Takes over the pressure of a sample that was only guessed.
    func refine(_ index: Int, to sample: StrokeSample) {
        guard samples.indices.contains(index) else { return }
        samples[index] = sample
        // What is already final has been painted, and stays as it is.
        if index >= settled { update() }
    }

    func predict(_ next: [StrokeSample]) {
        forgetPrediction()
        let count = samples.count
        for sample in next { add(sample) }
        predicted = next.map(\.point)
        if widths != nil {
            smooth()
            predictedFactors = Array(factors[count...])
            note(predictedFactors[...])
            samples.removeSubrange(count...)
            distances.removeSubrange(count...)
            raw.removeSubrange(count...)
            factors.removeSubrange(count...)
        } else {
            samples.removeSubrange(count...)
            distances.removeSubrange(count...)
        }
        points.removeSubrange(count...)
    }

    func end() {
        forgetPrediction()
        hasEnded = true
    }

    private func forgetPrediction() {
        guard !predicted.isEmpty else { return }
        predicted = []
        predictedFactors = []
        // The widths near the end were averaged with what was predicted.
        if widths != nil { smooth() }
    }

    private func add(_ sample: StrokeSample) {
        distances.append(samples.last.map { distances[distances.count - 1] + $0.point.distance(to: sample.point) } ?? 0)
        samples.append(sample)
        points.append(sample.point)
        if widths != nil {
            raw.append(0)
            factors.append(1)
        }
    }

    private func update() {
        guard let widths else {
            finalCount = samples.count
            return
        }
        smooth()
        let count = samples.count
        while settled < count, isSettled(settled, widths) { settled += 1 }
        let length = distances[count - 1]
        while finalCount < count {
            // Everything that will ever be averaged with it has arrived.
            let end = distances[finalCount] + widths.reach
            guard length > end else { break }
            var high = finalCount
            while distances[high] <= end { high += 1 }
            guard high <= settled else { break }
            note(factors[finalCount...finalCount])
            finalCount += 1
            while finalCount < count, distances[low] < distances[finalCount] - widths.reach { low += 1 }
        }
        if length > 0 { note(factors[finalCount...]) }
    }

    private func isSettled(_ index: Int, _ widths: StrokeWidths) -> Bool {
        if widths.source == .speed { return index + StrokeWidths.speedSpan < samples.count }
        return samples[index].estimate == nil || samples.count - 1 - index >= Self.patience
    }

    private func note(_ values: ArraySlice<Double>) {
        if !isVariable, values.contains(where: { $0 < StrokeWidths.plain }) { isVariable = true }
    }

    /// Averages the widths that are not final, the same way as `StrokeWidths.profile`.
    private func smooth() {
        guard let widths, finalCount < samples.count else { return }
        let count = samples.count
        for i in max(low, settled)..<count {
            raw[i] = widths.source == .pressure ? samples[i].pressure : widths.slowness(at: i, samples, distances)
        }
        var sum = 0.0
        var first = low
        var high = low
        for i in finalCount..<count {
            while high < count, distances[high] <= distances[i] + widths.reach {
                sum += raw[high]
                high += 1
            }
            while distances[first] < distances[i] - widths.reach {
                sum -= raw[first]
                first += 1
            }
            factors[i] = widths.factor(sum / Double(high - first))
        }
    }
}

extension Editor {
    /// The stroke being drawn, when a view has asked to draw it itself.
    public var liveStroke: LiveStroke? { gesture?.live }

    /// Asks for the freehand stroke in progress to be told as `liveStroke`
    /// instead of being rebuilt in `preview` with every sample. That is only
    /// done for a plain line and fill; other looks stay in the preview.
    public func startLiveStroke() {
        guard var current = gesture, current.live == nil, case .stroke(let samples) = current.kind,
              tool != .eraser, let element = liveElement(), let style = element.style else { return }
        let source = options.widthSource
        let follows = source != .fixed && (source != .pressure || current.stylus)
        let widths = follows ? StrokeWidths(source: source, thin: options.thinEnd, scale: viewScale) : nil
        current.live = LiveStroke(style: style, opacity: element.opacity, widths: widths, samples: samples)
        gesture = current
    }

    /// The new line without its path, or nil when it takes more than a plain
    /// line and a flat fill to show it.
    private func liveElement() -> Element? {
        let element = styled(PathData(nodes: [], closed: false), fill: tool == .closedFreehand)
        guard guide == nil, !drawing.settings.outlineMode, element.blendMode == .normal, element.shadow == nil,
              let style = element.style, style.masked == nil, style.fill == nil || style.fill?.color != nil else { return nil }
        if let stroke = style.stroke {
            guard stroke.effectiveDash.isEmpty, stroke.brush == nil, stroke.profile == nil else { return nil }
        }
        return element
    }

    /// Whether the live stroke still shows what would be drawn, for settings
    /// can change in the middle of it.
    func keepsLiveStroke(_ live: LiveStroke) -> Bool {
        guard let element = liveElement() else { return false }
        return element.style == live.style && element.opacity == live.opacity
    }

    /// Tells views that the end of the live stroke has changed.
    func notifyLiveStroke(_ live: LiveStroke) {
        var change = ChangeSet()
        let start = max(0, live.finalCount - 1)
        if let tail = Rect.bounding(Array(live.points[start...]) + live.predicted) {
            change.dirty = tail.expanded(by: (live.style.stroke?.width ?? 0) * LineStyle.miterLimit / 2)
        }
        change.selectionChanged = true
        notify(change)
    }
}
