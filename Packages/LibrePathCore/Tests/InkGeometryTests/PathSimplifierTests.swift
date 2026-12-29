import Foundation
import Testing
@testable import InkGeometry

@Suite struct PathSimplifierTests {
    /// The furthest either outline strays from the other.
    private func deviation(_ a: PathData, _ b: PathData) -> Double {
        func oneWay(_ from: PathData, _ to: PathData) -> Double {
            var worst = 0.0
            for segment in from.segments {
                for step in 0...16 {
                    worst = max(worst, to.nearest(to: segment.point(at: Double(step) / 16))?.distance ?? .infinity)
                }
            }
            return worst
        }
        return max(oneWay(a, b), oneWay(b, a))
    }

    private func handDrawn(_ count: Int, seed: UInt64) -> PathData {
        var random = SeededGenerator(seed: seed)
        return PathData(points: (0..<count).map { i in
            let t = Double(i) / Double(count - 1)
            return Vec2(t * 400 + .random(in: -0.3...0.3, using: &random),
                        60 * sin(t * 9) + .random(in: -0.3...0.3, using: &random))
        })
    }

    @Test func aTracedCircleBecomesAHandfulOfEvenCurves() {
        let circle = PathData(points: (0..<64).map { .polar(radius: 50, angle: Double($0) / 64 * 2 * .pi) }, closed: true)
        let simple = PathSimplifier(tolerance: 0.15).simplified(circle)
        #expect(simple.closed)
        #expect((3...4).contains(simple.nodes.count))
        #expect(deviation(circle, simple) <= 0.16)
        let lengths = simple.segments.map(\.length)
        #expect(lengths.min()! > lengths.max()! * 0.6)
        #expect(simple.nodes.allSatisfy { !$0.isCorner })
    }

    @Test func aHandDrawnLineKeepsItsShapeAndEnds() {
        for seed in 1...6 as ClosedRange<UInt64> {
            let path = handDrawn(180, seed: seed)
            let simple = PathSimplifier(tolerance: 1).simplified(path)
            #expect(simple.nodes.count < 12)
            #expect(deviation(path, simple) <= 1.05)
            #expect(simple.nodes.first?.anchor == path.nodes.first?.anchor)
            #expect(simple.nodes.last?.anchor == path.nodes.last?.anchor)
        }
    }

    @Test func cornersStayExactlyWhereTheyAre() {
        // A star whose edges carry many needless points.
        let star = PathData.star(center: .zero, tip: Vec2(0, 100), points: 5, innerRatio: 0.4)
        var dense = star
        for _ in 0..<4 { dense = dense.addingMidpointNodes() }
        let simple = PathSimplifier(tolerance: 0.5).simplified(dense)
        #expect(simple.nodes.count == star.nodes.count)
        #expect(Set(simple.nodes.map(\.anchor)) == Set(star.nodes.map(\.anchor)))
        #expect(simple.nodes.allSatisfy { !$0.hasInPoint && !$0.hasOutPoint })
    }

    @Test func aRoundedRectangleKeepsItsStraightSides() {
        let shape = PathData.roundedRectangle(Rect(x: 0, y: 0, width: 200, height: 100), cornerRadius: 20)
        let simple = PathSimplifier(tolerance: 0.2).simplified(shape.addingMidpointNodes().addingMidpointNodes())
        #expect(simple.nodes.count <= 8)
        #expect(simple.segments.count { $0.isStraight } == 4)
        #expect(deviation(shape, simple) <= 0.21)
    }

    @Test func aJitteryCornerIsOneCorner() {
        var random = SeededGenerator(seed: 9)
        func jitter() -> Double { .random(in: -0.2...0.2, using: &random) }
        let points = (0..<100).map { Vec2(Double($0) + jitter(), jitter()) } + (0...100).map { Vec2(100 + jitter(), Double($0) + jitter()) }
        let simple = PathSimplifier(tolerance: 1).simplified(PathData(points: points))
        #expect(simple.nodes.count == 3)
        #expect(simple.nodes[1].anchor.distance(to: Vec2(100, 0)) < 1)
    }

    @Test func neverAddsNodesAndLeavesSimpleShapesAlone() {
        for shape in [PathData.rectangle(Rect(x: 0, y: 0, width: 50, height: 30)), PathData.oval(in: Rect(x: 0, y: 0, width: 80, height: 40)),
                      PathData.line(from: .zero, to: Vec2(10, 10)), PathData(points: [Vec2(1, 1)])] {
            let simple = PathSimplifier(tolerance: 0.01).simplified(shape)
            #expect(simple == shape)
        }
        for (index, segment) in randomSegments(40, seed: 3).enumerated() {
            let path = PathData(segments: [segment], closed: false).addingMidpointNodes().addingMidpointNodes()
            for amount in [0.05, 1, 20] {
                let simple = PathSimplifier(tolerance: amount, keepsCorners: index % 2 == 0).simplified(path)
                #expect(simple.nodes.count <= path.nodes.count)
                #expect(deviation(path, simple) <= amount * 1.05)
            }
        }
    }

    @Test func moreToleranceNeverNeedsManyMoreNodes() {
        let path = handDrawn(400, seed: 11)
        var last = path.nodes.count
        for tolerance in [0.5, 1, 2, 4, 8, 16] {
            let count = PathSimplifier(tolerance: tolerance).simplified(path).nodes.count
            #expect(count <= last + 1, "\(tolerance): \(count) after \(last)")
            last = count
        }
    }

    @Test func onlyThePickedStretchChanges() {
        let path = handDrawn(120, seed: 5)
        let simple = PathSimplifier(tolerance: 1).simplified(path, between: [30, 90])
        #expect(Array(simple.nodes.prefix(30)) == Array(path.nodes.prefix(30)))
        #expect(Array(simple.nodes.suffix(29)) == Array(path.nodes.suffix(29)))
        #expect(simple.nodes.count < 80)
        #expect(PathSimplifier(tolerance: 1).simplified(path, between: [30]) == path)

        // Around the start of a closed contour, the wide unpicked side stays.
        let ring = PathData(points: (0..<60).map { .polar(radius: 100, angle: Double($0) / 60 * 2 * .pi) }, closed: true)
        let part = PathSimplifier(tolerance: 1).simplified(ring, between: [50, 0, 10])
        #expect(part.closed)
        #expect(Set(ring.nodes[11..<50]).isSubset(of: Set(part.nodes)))
        #expect(part.nodes.count < 50)
        #expect(deviation(ring, part) <= 1.05)
    }

    @Test func aTinyContourSurvivesALargeTolerance() {
        let dot = PathData(points: (0..<40).map { .polar(radius: 1, angle: Double($0) / 40 * 2 * .pi) }, closed: true)
        let simple = PathSimplifier(tolerance: 50).simplified(dot)
        #expect(simple.nodes.count >= 2)
        #expect((simple.bounds?.width ?? 0) > 1.7)
    }

    @Test func aLongOutlineIsQuick() {
        let path = handDrawn(5000, seed: 2)
        let start = ContinuousClock.now
        _ = PathSimplifier(tolerance: 1).simplified(path)
        #expect(ContinuousClock.now - start < .seconds(1))
    }
}
