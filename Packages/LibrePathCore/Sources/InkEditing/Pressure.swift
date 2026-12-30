import Foundation
import InkGeometry
import InkModel

/// One place a freehand stroke passed, and how it did.
struct StrokeSample: Hashable, Sendable {
    var point: Vec2
    /// From 0 to 1.
    var pressure: Double
    /// Seconds on any clock.
    var time: Double
    /// Names a pressure the system has only guessed so far.
    var estimate: Int?

    init(_ event: PointerEvent) { self.init(event.location, pressure: event.pressure, time: event.time, estimate: event.estimate) }

    init(_ point: Vec2, pressure: Double = 1, time: Double = 0, estimate: Int? = nil) {
        self.point = point
        self.pressure = pressure
        self.time = time
        self.estimate = estimate
    }
}

/// What a freehand stroke's width follows.
public enum StrokeWidthSource: Int, CaseIterable, Hashable, Sendable {
    case fixed, pressure, speed
}

/// Turns pressure or speed into widths along a freehand stroke.
struct StrokeWidths {
    var source: StrokeWidthSource
    /// The share of the full width left at no pressure, or at full speed.
    var thin: Double
    /// Screen points per document point.
    var scale: Double

    /// Pressure is averaged over this many screen points, since a hand is never quite steady.
    private static let window = 8.0
    /// Screen points per second at which a line is halfway to its thinnest.
    private static let briskSpeed = 900.0
    /// Speed is taken over this many samples to either side.
    static let speedSpan = 3
    /// A line this close to full width all along counts as a plain one.
    static let plain = 0.98

    /// How far to either side pressure is averaged, in document units.
    var reach: Double { Self.window / scale }

    /// Nil when the stroke is as wide as it can be all along.
    func profile(of samples: [StrokeSample]) -> WidthProfile? {
        guard source != .fixed, samples.count > 1 else { return nil }
        var distances = [0.0]
        for (a, b) in zip(samples, samples.dropFirst()) {
            distances.append(distances[distances.count - 1] + a.point.distance(to: b.point))
        }
        let length = distances[distances.count - 1]
        guard length > 0 else { return nil }
        let raw = source == .pressure ? samples.map(\.pressure) : samples.indices.map { slowness(at: $0, samples, distances) }
        let smooth = averaged(raw, distances, reach: reach)
        let stops = zip(distances, smooth).map { distance, value in
            WidthProfile.Stop(distance / length, factor(value))
        }
        guard stops.contains(where: { $0.left < Self.plain }) else { return nil }
        return WidthProfile(Self.reduced(stops))
    }

    /// The share of the full width that pressure or slowness asks for.
    func factor(_ value: Double) -> Double {
        let thin = min(1, max(0, thin))
        return thin + (1 - thin) * pow(min(1, max(0, value)), 0.7)
    }

    /// 1 for a pen at rest, towards 0 the faster it goes.
    func slowness(at i: Int, _ samples: [StrokeSample], _ distances: [Double]) -> Double {
        // Single events come at uneven times, so the speed is taken over a few.
        let a = max(0, i - Self.speedSpan), b = min(samples.count - 1, i + Self.speedSpan)
        let time = samples[b].time - samples[a].time
        guard time > 0 else { return 1 }
        let share = (distances[b] - distances[a]) * scale / time / Self.briskSpeed
        return 1 / (1 + share * share)
    }

    private func averaged(_ values: [Double], _ distances: [Double], reach: Double) -> [Double] {
        var sum = 0.0
        var low = 0
        var high = 0
        return values.indices.map { i in
            while high < values.count, distances[high] <= distances[i] + reach {
                sum += values[high]
                high += 1
            }
            while distances[low] < distances[i] - reach {
                sum -= values[low]
                low += 1
            }
            return sum / Double(high - low)
        }
    }

    /// As few stops as tell the widths to within two percent, after Douglas and Peucker.
    /// A line too long for that keeps the stops that tell the most.
    static func reduced(_ stops: [WidthProfile.Stop]) -> [WidthProfile.Stop] {
        /// The stop between two others that lies farthest from the straight run between them.
        func worst(_ a: Int, _ b: Int) -> (index: Int, error: Double)? {
            guard b - a > 1 else { return nil }
            let first = stops[a], last = stops[b]
            let span = last.position - first.position
            var worst = (index: a, error: 0.0)
            for i in (a + 1)..<b {
                let t = span > 0 ? (stops[i].position - first.position) / span : 0.5
                let error = abs(stops[i].left - first.left - (last.left - first.left) * t)
                if error > worst.error { worst = (i, error) }
            }
            return worst.index == a ? nil : worst
        }

        var kept = [0, stops.count - 1]
        var open = [(0, stops.count - 1)]
        while let (a, b) = open.popLast() {
            guard let worst = worst(a, b), worst.error > 0.02 else { continue }
            kept.append(worst.index)
            open += [(a, worst.index), (worst.index, b)]
        }
        if kept.count > WidthProfile.maximumStops {
            // Loosening the tolerance until they fit can leave next to none, and
            // a line that has lost its widths. The largest errors first instead.
            kept = [0, stops.count - 1]
            var spans = [(a: 0, b: stops.count - 1, worst: worst(0, stops.count - 1))]
            while kept.count < WidthProfile.maximumStops {
                let errors = spans.map { $0.worst?.error ?? 0 }
                guard let next = errors.indices.max(by: { errors[$0] < errors[$1] }),
                      let split = spans[next].worst else { break }
                let (a, b) = (spans[next].a, spans[next].b)
                kept.append(split.index)
                spans[next] = (a, split.index, worst(a, split.index))
                spans.append((split.index, b, worst(split.index, b)))
            }
        }
        return kept.sorted().map { stops[$0] }
    }
}

extension Editor {
    /// A freehand line with the widths that belong to its samples. Only a stylus knows pressure; a
    /// finger or mouse always says the same.
    func freehand(_ path: PathData, _ samples: [StrokeSample], stylus: Bool, fill: Bool) -> Element {
        var element = styled(path, fill: fill)
        let widths = StrokeWidths(source: options.widthSource, thin: options.thinEnd, scale: viewScale)
        if options.widthSource != .pressure || stylus, let profile = widths.profile(of: samples) {
            element.style?.stroke?.profile = profile
            element.style?.stroke?.cap = .round
        }
        return element
    }

    /// Takes over a pressure that was only guessed when it was sent.
    public func refinePressure(_ estimate: Int, to pressure: Double) {
        guard var current = gesture, case .stroke(var samples) = current.kind,
              let index = samples.lastIndex(where: { $0.estimate == estimate }) else { return }
        // Let go of the other holders, so that the samples are not copied.
        gesture = nil
        current.kind = .none
        samples[index].pressure = pressure
        samples[index].estimate = nil
        current.live?.refine(index, to: samples[index])
        current.kind = .stroke(samples)
        gesture = current
    }
}
