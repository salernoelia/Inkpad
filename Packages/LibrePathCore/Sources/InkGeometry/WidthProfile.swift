import Foundation

/// How the width of a stroke changes along its path. Each stop scales half of the stroke's width on
/// either side, so 1 on both sides is the plain stroke.
public struct WidthProfile: Hashable, Sendable, Codable {
    public struct Stop: Hashable, Sendable, Codable {
        /// The share of the path's length, from 0 to 1.
        public var position: Double
        /// Factors for the side to the left and to the right of the path's direction.
        public var left: Double
        public var right: Double

        public init(_ position: Double, left: Double, right: Double) {
            self.position = position
            self.left = left
            self.right = right
        }

        public init(_ position: Double, _ both: Double) { self.init(position, left: both, right: both) }

        public var widest: Double { max(left, right) }
    }

    /// Sorted by position, with one at either end.
    public private(set) var stops: [Stop]

    public static let maximumStops = 32
    public static let maximumFactor = 8.0
    /// Stops closer together than this would be one step in width.
    public static let minimumGap = 1e-4

    /// Sorts and limits what it is given. Nil when nothing usable is left.
    public init?(_ stops: [Stop]) {
        var sorted = stops.filter { $0.position.isFinite && $0.left.isFinite && $0.right.isFinite }.map { stop in
            func limited(_ factor: Double) -> Double { min(Self.maximumFactor, max(0, factor)) }
            return Stop(min(1, max(0, stop.position)), left: limited(stop.left), right: limited(stop.right))
        }
        sorted.sort { $0.position < $1.position }
        var kept: [Stop] = []
        for stop in sorted {
            if let last = kept.last, stop.position - last.position < Self.minimumGap { kept[kept.count - 1] = stop } else { kept.append(stop) }
        }
        guard var first = kept.first, var last = kept.last else { return nil }
        if first.position > Self.minimumGap { kept.insert(Stop(0, left: first.left, right: first.right), at: 0) } else {
            first.position = 0
            kept[0] = first
        }
        if last.position < 1 - Self.minimumGap || kept.count == 1 {
            kept.append(Stop(1, left: last.left, right: last.right))
        } else {
            last.position = 1
            kept[kept.count - 1] = last
        }
        guard kept.count <= Self.maximumStops else { return nil }
        self.stops = kept
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        guard let profile = WidthProfile(try container.decode([Stop].self, forKey: .stops)) else {
            throw DecodingError.dataCorruptedError(forKey: .stops, in: container, debugDescription: "No usable width stops")
        }
        self = profile
    }

    /// Whether every stop is as wide as the plain stroke.
    public var isUniform: Bool { stops.allSatisfy { abs($0.left - 1) < 1e-6 && abs($0.right - 1) < 1e-6 } }

    public var widest: Double { stops.reduce(0) { max($0, $1.widest) } }

    public var reversed: WidthProfile {
        var copy = self
        copy.stops = stops.reversed().map { Stop(1 - $0.position, left: $0.right, right: $0.left) }
        return copy
    }

    /// The same widths with the sides swapped, as seen in a mirror.
    public var mirrored: WidthProfile {
        var copy = self
        copy.stops = stops.map { Stop($0.position, left: $0.right, right: $0.left) }
        return copy
    }

    /// The widths of the part of the path between two shares of its length.
    public func part(from start: Double, to end: Double) -> WidthProfile {
        guard end - start > Self.minimumGap else { return self }
        let curve = Curve(self)
        func stop(_ position: Double) -> Stop {
            let factors = curve.factors(at: position)
            return Stop((position - start) / (end - start), left: factors.left, right: factors.right)
        }
        let inside = stops.map(\.position).filter { $0 > start + Self.minimumGap && $0 < end - Self.minimumGap }
        return WidthProfile(([start] + inside + [end]).map(stop)) ?? self
    }

    /// This profile followed by another, where this one covers `share` of the whole length.
    public func followed(by next: WidthProfile, share: Double) -> WidthProfile {
        var joined = stops.map { Stop($0.position * share, left: $0.left, right: $0.right) }
        // Both ends meet in one place; a sudden step there would be a notch.
        if let last = joined.popLast(), let first = next.stops.first {
            joined.append(Stop(share, left: (last.left + first.left) / 2, right: (last.right + first.right) / 2))
        }
        joined += next.stops.dropFirst().map { Stop(share + $0.position * (1 - share), left: $0.left, right: $0.right) }
        return WidthProfile(joined) ?? WidthProfile(Self.thinned(joined, count: Self.maximumStops)) ?? self
    }

    /// Drops the stops that say least until no more than `count` are left.
    static func thinned(_ stops: [Stop], count: Int) -> [Stop] {
        var stops = stops
        while stops.count > max(2, count) {
            var least = (index: 1, change: Double.infinity)
            for i in 1..<(stops.count - 1) {
                let a = stops[i - 1], b = stops[i], c = stops[i + 1]
                let t = c.position > a.position ? (b.position - a.position) / (c.position - a.position) : 0.5
                let change = max(abs(b.left - a.left - (c.left - a.left) * t), abs(b.right - a.right - (c.right - a.right) * t))
                if change < least.change { least = (i, change) }
            }
            stops.remove(at: least.index)
        }
        return stops
    }

    /// Reads widths between the stops. Monotone cubics pass through every stop without swinging past it.
    public struct Curve: Sendable {
        private let stops: [Stop]
        private let left: [Double]
        private let right: [Double]

        public init(_ profile: WidthProfile) {
            stops = profile.stops
            left = Self.slopes(stops, \.left)
            right = Self.slopes(stops, \.right)
        }

        public func factors(at position: Double) -> (left: Double, right: Double) {
            guard position > 0 else { return (stops[0].left, stops[0].right) }
            guard position < 1 else { return (stops[stops.count - 1].left, stops[stops.count - 1].right) }
            var low = 0
            var high = stops.count - 1
            while high - low > 1 {
                let middle = (low + high) / 2
                if stops[middle].position <= position { low = middle } else { high = middle }
            }
            let gap = stops[high].position - stops[low].position
            let t = (position - stops[low].position) / gap
            func value(_ side: KeyPath<Stop, Double>, _ slopes: [Double]) -> Double {
                let a = stops[low][keyPath: side], b = stops[high][keyPath: side]
                let t2 = t * t, t3 = t2 * t
                let result = a * (2 * t3 - 3 * t2 + 1) + slopes[low] * gap * (t3 - 2 * t2 + t)
                    + b * (3 * t2 - 2 * t3) + slopes[high] * gap * (t3 - t2)
                return max(0, result)
            }
            return (value(\.left, left), value(\.right, right))
        }

        /// Slopes after Fritsch and Carlson.
        private static func slopes(_ stops: [Stop], _ side: KeyPath<Stop, Double>) -> [Double] {
            let rises = zip(stops, stops.dropFirst()).map {
                ($1[keyPath: side] - $0[keyPath: side]) / ($1.position - $0.position)
            }
            var result = [Double](repeating: 0, count: stops.count)
            result[0] = rises[0]
            result[stops.count - 1] = rises[rises.count - 1]
            for i in 1..<max(1, stops.count - 1) where rises[i - 1] * rises[i] > 0 {
                result[i] = (rises[i - 1] + rises[i]) / 2
            }
            for (i, rise) in rises.enumerated() {
                guard rise != 0 else {
                    result[i] = 0
                    result[i + 1] = 0
                    continue
                }
                let a = result[i] / rise, b = result[i + 1] / rise
                let size = (a * a + b * b).squareRoot()
                if size > 3 {
                    result[i] = 3 * a / size * rise
                    result[i + 1] = 3 * b / size * rise
                }
            }
            return result
        }
    }
}
