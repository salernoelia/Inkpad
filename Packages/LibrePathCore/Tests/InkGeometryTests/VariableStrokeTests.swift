import Foundation
import Testing
@testable import InkGeometry

@Suite struct WidthProfileTests {
    private func profile(_ stops: [(Double, Double)]) -> WidthProfile { WidthProfile(stops.map { .init($0.0, $0.1) })! }

    @Test func stopsAreSortedLimitedAndCoverThePath() {
        let messy = WidthProfile([.init(0.7, 99), .init(0.2, -1), .init(.nan, 1)])!
        #expect(messy.stops.map(\.position) == [0, 0.2, 0.7, 1])
        #expect(messy.stops.map(\.left) == [0, 0, WidthProfile.maximumFactor, WidthProfile.maximumFactor])
        #expect(WidthProfile([]) == nil)
        #expect(WidthProfile([.init(0.4, 1)])!.isUniform)
        #expect(WidthProfile((0..<40).map { .init(Double($0) / 39, 1) }) == nil)
    }

    @Test func widthsPassThroughStopsWithoutOvershooting() {
        let curve = WidthProfile.Curve(profile([(0, 0), (0.1, 2), (0.6, 2), (0.8, 0.5), (1, 1)]))
        for (position, width) in [(0, 0), (0.1, 2), (0.6, 2), (0.8, 0.5), (1, 1)] {
            #expect(abs(curve.factors(at: position).left - width) < 1e-9)
        }
        for i in 0...200 {
            let factor = curve.factors(at: Double(i) / 200).right
            #expect(factor >= 0 && factor <= 2 + 1e-9)
        }
        #expect(abs(curve.factors(at: 0.35).left - 2) < 1e-9)
    }

    @Test func reversingSwapsSidesAndEnds() {
        let one = WidthProfile([.init(0, left: 1, right: 2), .init(0.3, left: 0, right: 1), .init(1, left: 3, right: 4)])!
        #expect(one.reversed.stops.first == .init(0, left: 4, right: 3))
        #expect(one.reversed.reversed.stops.count == 3)
        #expect(one.mirrored.mirrored == one)
    }

    @Test func partsAndJoinsKeepTheWidths() {
        let whole = profile([(0, 0), (0.5, 2), (1, 0)])
        let half = whole.part(from: 0.5, to: 1)
        #expect(half.stops.first!.left == 2 && half.stops.last!.left == 0)
        let joined = whole.part(from: 0, to: 0.5).followed(by: half, share: 0.5)
        #expect(joined.stops.count == 3)
        #expect(joined.stops[1].left == 2)
        let long = WidthProfile((0..<32).map { .init(Double($0) / 31, Double($0 % 3)) })!
        #expect(long.followed(by: long, share: 0.5).stops.count <= WidthProfile.maximumStops)
    }

    @Test func decodingRepairsOrRefuses() throws {
        let good = profile([(0, 0.2), (1, 1)])
        #expect(try JSONDecoder().decode(WidthProfile.self, from: JSONEncoder().encode(good)) == good)
        #expect(throws: (any Error).self) { try JSONDecoder().decode(WidthProfile.self, from: Data(#"{"stops":[]}"#.utf8)) }
    }
}

@Suite struct VariableStrokeTests {
    private static let bulge = WidthProfile([.init(0, 0.2), .init(0.4, 1), .init(0.7, 0.6), .init(1, 0.1)])!

    private static let shapes: [(String, PathData)] = [
        ("line", .line(from: Vec2(0, 0), to: Vec2(200, 40))),
        ("hairpin", PathData(segments: [BezierSegment(p0: Vec2(0, 0), c1: Vec2(300, 0), c2: Vec2(300, 10), p1: Vec2(0, 10))], closed: false)),
        ("loop", PathData(segments: [BezierSegment(p0: Vec2(0, 0), c1: Vec2(200, 120), c2: Vec2(-100, 120), p1: Vec2(100, 0))], closed: false)),
        ("cusp", PathData(segments: [BezierSegment(p0: Vec2(0, 0), c1: Vec2(100, 100), c2: Vec2(0, 100), p1: Vec2(100, 0))], closed: false)),
        ("spiral", .spiral(center: .zero, end: Vec2(100, 0), decay: 80)),
        ("zigzag", PathData(points: [Vec2(0, 0), Vec2(80, 60), Vec2(10, 70), Vec2(90, 130), Vec2(0, 131)])),
        ("doubled back", PathData(points: [Vec2(0, 0), Vec2(100, 0), Vec2(20, 0)])),
        ("figure eight", PathData(nodes: [
            BezierNode(inPoint: Vec2(-60, 60), anchor: .zero, outPoint: Vec2(60, -60)),
            BezierNode(inPoint: Vec2(120, 60), anchor: Vec2(120, 0), outPoint: Vec2(120, -60)),
            BezierNode(inPoint: Vec2(60, 60), anchor: .zero, outPoint: Vec2(-60, -60)),
            BezierNode(inPoint: Vec2(-120, 60), anchor: Vec2(-120, 0), outPoint: Vec2(-120, -60)),
        ], closed: true)),
        ("oval", .oval(in: Rect(x: 0, y: 0, width: 30, height: 90))),
        ("star", .star(center: .zero, tip: Vec2(0, 80), points: 5, innerRatio: 0.4)),
    ]

    /// Closely spaced places on the path with the share of its length.
    private func places(_ path: PathData) -> [(point: Vec2, share: Double)] {
        var points = [path.nodes[0].anchor]
        for segment in path.segments { points += (1...60).map { segment.point(at: Double($0) / 60) } }
        var distances = [0.0]
        for (a, b) in zip(points, points.dropFirst()) { distances.append(distances.last! + a.distance(to: b)) }
        return zip(points, distances).map { ($0, $1 / distances.last!) }
    }

    /// Compares the outline with what a round brush of changing size would cover.
    @Test(arguments: shapes.indices, [4.0, 24, 60])
    func coversWhatARoundBrushCovers(index: Int, width: Double) throws {
        let (name, path) = Self.shapes[index]
        let curve = WidthProfile.Curve(Self.bulge)
        let brush = places(path).map { ($0.point, width / 2 * curve.factors(at: $0.share).left) }
        let outline = VariableStroke(width: width, profile: Self.bulge, tolerance: 0.05).outline(of: path)
        #expect(outline.allSatisfy { $0.closed && $0.isFinite })
        let polygons = outline.map { $0.flattened(tolerance: 0.02) }
        // Tapering tilts the edges, which a brush reaches slightly past.
        let slack = 0.4 + width * 0.02

        var random = SeededGenerator(seed: UInt64(index) + 1)
        let box = try #require(path.bounds).expanded(by: width)
        var holes = 0, spills = 0
        for _ in 0..<1200 {
            let p = Vec2(.random(in: box.minX...box.maxX, using: &random), .random(in: box.minY...box.maxY, using: &random))
            let depth = zip(brush, brush.dropFirst()).reduce(-Double.infinity) { deepest, pair in
                let step = pair.1.0 - pair.0.0
                let t = step == .zero ? 0 : min(1, max(0, (p - pair.0.0).dot(step) / step.lengthSquared))
                return max(deepest, pair.0.1 + (pair.1.1 - pair.0.1) * t - (pair.0.0 + step * t).distance(to: p))
            }
            guard abs(depth) > slack else { continue }
            let winding = polygons.reduce(0) { $0 + PathData.winding(of: p, in: $1).winding }
            if depth > 0, winding == 0 { holes += 1 }
            if depth < 0, winding != 0 { spills += 1 }
        }
        #expect(holes == 0, "\(name) at \(width)")
        #expect(spills == 0, "\(name) at \(width)")
    }

    @Test func everyPieceRunsTheSameWayRound() {
        for (name, path) in Self.shapes {
            for piece in VariableStroke(width: 30, profile: Self.bulge).outline(of: path) {
                let points = piece.flattened(tolerance: 0.01)
                let area = zip(points, points.dropFirst() + [points[0]]).reduce(0) { $0 + $1.0.cross($1.1) }
                #expect(area < 1e-3, "\(name)")
            }
        }
    }

    @Test func aGentleStrokeIsOneCleanOutline() {
        let path = PathData(segments: [BezierSegment(p0: .zero, c1: Vec2(60, 60), c2: Vec2(140, 60), p1: Vec2(200, 0))], closed: false)
        let taper = WidthProfile([.init(0, 1), .init(1, 0)])!
        let outline = VariableStroke(width: 12, profile: taper, cap: .butt).outline(of: path)
        #expect(outline.count == 1)
        #expect(outline[0].nodes.count < 12)
        // The far end is a point.
        #expect(outline[0].nodes.contains { $0.anchor.distance(to: Vec2(200, 0)) < 1e-6 })
    }

    @Test func sidesDifferInTheDirectionOfThePath() {
        let left = WidthProfile([.init(0, left: 1, right: 0), .init(1, left: 1, right: 0)])!
        let box = VariableStroke(width: 10, profile: left, cap: .butt).outline(of: .line(from: .zero, to: Vec2(100, 0)))[0].bounds!
        #expect(abs(box.minY) < 1e-9 && abs(box.maxY - 5) < 1e-9)
    }

    @Test func nothingToDrawGivesNothing() {
        let none = WidthProfile([.init(0, 0), .init(1, 0)])!
        #expect(VariableStroke(width: 10, profile: none).outline(of: .line(from: .zero, to: Vec2(9, 9))).isEmpty)
        #expect(VariableStroke(width: 0, profile: Self.bulge).outline(of: .line(from: .zero, to: Vec2(9, 9))).isEmpty)
        #expect(VariableStroke(width: 10, profile: Self.bulge).outline(of: PathData()).isEmpty)
        #expect(VariableStroke(width: 10, profile: Self.bulge).outline(of: PathData(points: [.zero, .zero])).count == 1)
    }

    /// A stroke being drawn is outlined anew with every event.
    @Test func aLongFreehandLineIsQuick() {
        let path = PathData(points: (0..<2000).map { Vec2(Double($0) / 2, 40 * sin(Double($0) / 30)) })
        let start = ContinuousClock.now
        let outline = VariableStroke(width: 12, profile: Self.bulge, tolerance: 0.25).outline(of: path)
        #expect(ContinuousClock.now - start < .milliseconds(500))
        #expect(!outline.isEmpty)
    }
}
