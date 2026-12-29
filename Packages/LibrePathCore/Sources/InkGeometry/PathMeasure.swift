import Foundation

/// Finds places on a path by their share of its length, and the other way round.
public struct PathMeasure: Sendable {
    public struct Place: Hashable, Sendable {
        public var segment: Int
        public var t: Double
        public var point: Vec2
        /// Of length one, in the direction of the path.
        public var tangent: Vec2

        /// To the left of the path's direction.
        public var normal: Vec2 { Vec2(-tangent.y, tangent.x) }
    }

    public let path: PathData
    /// The distance from the start to each node, and to the end.
    private let distances: [Double]
    public var length: Double { distances.last ?? 0 }

    public init(_ path: PathData) {
        self.path = path
        var distances = [0.0]
        for segment in path.segments { distances.append(distances[distances.count - 1] + segment.length) }
        self.distances = distances
    }

    public func place(at share: Double) -> Place? {
        guard length > 0 else { return nil }
        let distance = min(1, max(0, share)) * length
        var low = 0
        var high = distances.count - 1
        while high - low > 1 {
            let middle = (low + high) / 2
            if distances[middle] <= distance { low = middle } else { high = middle }
        }
        let segment = path.segment(low)
        let t = distance >= length ? 1 : segment.parameter(atDistance: distance - distances[low])
        return Place(segment: low, t: t, point: segment.point(at: t), tangent: segment.tangent(at: t).normalized)
    }

    public func share(segment: Int, t: Double) -> Double {
        guard length > 0, path.segmentCount > segment else { return 0 }
        return (distances[segment] + path.segment(segment).length(upTo: t)) / length
    }
}

extension WidthProfile {
    /// The widths a path takes over from the ones it was made of. Every stop goes where its place on
    /// the old path is on the new one. Paths without a profile count as plain.
    public static func carried(from sources: [(path: PathData, profile: WidthProfile?)], to path: PathData) -> WidthProfile? {
        guard sources.contains(where: { $0.profile != nil }) else { return nil }
        let target = PathMeasure(path)
        var stops: [Stop] = []
        for source in sources {
            let profile = source.profile ?? WidthProfile([Stop(0, 1), Stop(1, 1)])!
            let measure = PathMeasure(source.path)
            let near = max(1e-3, measure.length * 1e-3)
            func turned(_ place: PathMeasure.Place, _ location: PathData.Location) -> Bool {
                path.segment(location.segment).tangent(at: location.t).dot(place.tangent) < 0
            }
            guard let middle = measure.place(at: 0.37), let found = path.nearest(to: middle.point) else { continue }
            let backwards = turned(middle, found)
            // Stops in between hold the shape of a taper that now ends in the middle of a line.
            let curve = Curve(profile)
            let between = zip(profile.stops, profile.stops.dropFirst()).flatMap { a, b in
                [0.33, 0.67].map { t -> Stop in
                    let position = a.position + (b.position - a.position) * t
                    let factors = curve.factors(at: position)
                    return Stop(position, left: factors.left, right: factors.right)
                }
            }
            for stop in profile.stops + between {
                // Just inside the ends, where a closed path is not ambiguous.
                guard let place = measure.place(at: min(1 - 1e-4, max(1e-4, stop.position))),
                      let location = path.nearest(to: place.point), location.distance <= near else { continue }
                let share = target.share(segment: location.segment, t: location.t)
                stops.append(backwards ? Stop(share, left: stop.right, right: stop.left)
                    : Stop(share, left: stop.left, right: stop.right))
            }
        }
        stops.sort { $0.position < $1.position }
        return WidthProfile(thinned(stops, count: maximumStops - 2))
    }
}
