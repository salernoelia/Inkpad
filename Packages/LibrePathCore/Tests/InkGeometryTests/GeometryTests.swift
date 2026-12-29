import Foundation
import Testing
@testable import InkGeometry

/// Deterministic generator so property tests are reproducible.
struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

func randomSegments(_ count: Int, seed: UInt64) -> [BezierSegment] {
    var rng = SeededGenerator(seed: seed)
    func point() -> Vec2 { Vec2(.random(in: -200...200, using: &rng), .random(in: -200...200, using: &rng)) }
    return (0..<count).map { _ in BezierSegment(p0: point(), c1: point(), c2: point(), p1: point()) }
}

@Suite struct TransformTests {
    @Test func compositionOrderMatchesCoreGraphics() {
        // translate then scale about the origin, built the CGAffineTransform way
        let t = Transform.identity.translatedBy(10, 20).scaledBy(2, 3)
        #expect(t.apply(Vec2(1, 1)) == Vec2(12, 23))
        let explicit = Transform.scale(2, 3).concatenating(.translation(10, 20))
        #expect(explicit == t)
    }

    @Test func inverseUndoesTransform() throws {
        let t = Transform.rotation(0.7).concatenating(.scale(3, 0.5)).concatenating(.translation(5, -9))
        let inverse = try #require(t.inverted())
        let p = Vec2(13, -4)
        #expect(inverse.apply(t.apply(p)).approximatelyEquals(p, tolerance: 1e-9))
        #expect(Transform.scale(0, 1).inverted() == nil)
    }

    @Test func rotationAroundPivotKeepsPivot() {
        let pivot = Vec2(4, 5)
        let t = Transform.rotation(.pi / 2, around: pivot)
        #expect(t.apply(pivot).approximatelyEquals(pivot, tolerance: 1e-9))
        #expect(t.apply(pivot + Vec2(1, 0)).approximatelyEquals(pivot + Vec2(0, 1), tolerance: 1e-9))
    }
}

@Suite struct RectTests {
    @Test func normalisesNegativeSizes() {
        let r = Rect(x: 10, y: 10, width: -4, height: -6)
        #expect(r == Rect(x: 6, y: 4, width: 4, height: 6))
    }

    @Test func unionAndIntersection() {
        let a = Rect(x: 0, y: 0, width: 10, height: 10)
        let b = Rect(x: 5, y: 5, width: 10, height: 10)
        #expect(a.union(b) == Rect(x: 0, y: 0, width: 15, height: 15))
        #expect(a.intersection(b) == Rect(x: 5, y: 5, width: 5, height: 5))
        #expect(a.intersection(Rect(x: 20, y: 20, width: 1, height: 1)) == nil)
        #expect(Rect.union(nil, a) == a)
    }
}

@Suite struct SegmentTests {
    @Test func splitPreservesShape() {
        for segment in randomSegments(40, seed: 1) {
            let t = 0.37
            let (left, right) = segment.split(at: t)
            for u in stride(from: 0.0, through: 1.0, by: 0.125) {
                #expect(left.point(at: u).approximatelyEquals(segment.point(at: u * t), tolerance: 1e-7))
                #expect(right.point(at: u).approximatelyEquals(segment.point(at: t + u * (1 - t)), tolerance: 1e-7))
            }
        }
    }

    @Test func splittingALineKeepsHandlesRetracted() {
        let line = BezierSegment(line: Vec2(0, 0), Vec2(100, 0))
        let (left, right) = line.split(at: 0.3)
        #expect(left.isLine && right.isLine)
        #expect(left.p1.approximatelyEquals(line.point(at: 0.3)))
    }

    @Test func boundsContainEverySampleAndAreTight() {
        for segment in randomSegments(40, seed: 2) {
            let box = segment.bounds
            var sampled = Rect(segment.p0, segment.p0)
            for i in 0...2000 { sampled = sampled.union(segment.point(at: Double(i) / 2000)) }
            #expect(box.expanded(by: 1e-6).contains(sampled))
            #expect(abs(box.width - sampled.width) < 0.01 && abs(box.height - sampled.height) < 0.01)
        }
    }

    @Test func flatteningStaysWithinTolerance() {
        for segment in randomSegments(20, seed: 3) {
            let points = segment.flattened(tolerance: 0.25)
            for i in 0...50 {
                let p = segment.point(at: Double(i) / 50)
                var best = Double.infinity
                for j in 1..<points.count {
                    let a = points[j - 1], b = points[j]
                    let chord = b - a
                    let s = chord.lengthSquared > 0 ? min(1, max(0, (p - a).dot(chord) / chord.lengthSquared)) : 0
                    best = min(best, p.distance(to: a.lerp(to: b, s)))
                }
                #expect(best <= 0.3)
            }
        }
    }

    @Test func lengthMatchesPolylineLength() {
        for segment in randomSegments(20, seed: 4) {
            var polyline = 0.0
            var previous = segment.p0
            for i in 1...4000 {
                let p = segment.point(at: Double(i) / 4000)
                polyline += previous.distance(to: p)
                previous = p
            }
            #expect(abs(segment.length - polyline) / polyline < 0.005)
        }
    }

    @Test func parameterAtDistanceInvertsLength() {
        let segment = BezierSegment(p0: .zero, c1: Vec2(0, 100), c2: Vec2(100, 100), p1: Vec2(100, 0))
        let t = segment.parameter(atDistance: 60)
        #expect(abs(segment.length(upTo: t) - 60) < 1e-6)
    }

    @Test func nearestPointOnCurveAndLine() {
        let line = BezierSegment(line: .zero, Vec2(10, 0))
        let n = line.nearest(to: Vec2(3, 4))
        #expect(n.point.approximatelyEquals(Vec2(3, 0), tolerance: 1e-9))
        #expect(abs(n.distance - 4) < 1e-9)
        #expect(line.point(at: n.t).approximatelyEquals(n.point, tolerance: 1e-9))

        for segment in randomSegments(20, seed: 5) {
            let target = segment.point(at: 0.6)
            #expect(segment.nearest(to: target).distance < 0.05)
        }
    }

    @Test func rectIntersection() {
        let line = BezierSegment(line: Vec2(0, 0), Vec2(100, 100))
        #expect(line.intersects(Rect(x: 40, y: 40, width: 5, height: 5)))
        #expect(!line.intersects(Rect(x: 60, y: 10, width: 10, height: 10)))
    }

    @Test func segmentIntersections() {
        let a = BezierSegment(line: Vec2(0, 0), Vec2(10, 10))
        let b = BezierSegment(line: Vec2(0, 10), Vec2(10, 0))
        let hits = a.intersections(with: b)
        #expect(hits.count == 1)
        #expect(hits.first?.approximatelyEquals(Vec2(5, 5), tolerance: 0.01) == true)
    }
}

@Suite struct PathTests {
    let square = PathData.rectangle(Rect(x: 0, y: 0, width: 10, height: 10))

    @Test func containmentUnderBothFillRules() {
        let outer = PathData.rectangle(Rect(x: 0, y: 0, width: 100, height: 100))
        let inner = PathData.rectangle(Rect(x: 25, y: 25, width: 50, height: 50))
        let center = Vec2(50, 50)
        #expect(PathData.contains(center, paths: [outer, inner], fillRule: .nonZero))
        #expect(!PathData.contains(center, paths: [outer, inner], fillRule: .evenOdd))
        #expect(!PathData.contains(center, paths: [outer, inner.reversed()], fillRule: .nonZero))
        #expect(!PathData.contains(Vec2(150, 50), paths: [outer], fillRule: .nonZero))
    }

    @Test func reverseTwiceIsIdentity() {
        let path = PathData.oval(in: Rect(x: 0, y: 0, width: 40, height: 20))
        #expect(path.reversed().reversed() == path)
    }

    @Test func addingMidpointNodesKeepsOutline() throws {
        let oval = PathData.oval(in: Rect(x: 0, y: 0, width: 80, height: 40))
        let dense = oval.addingMidpointNodes()
        #expect(dense.nodes.count == 8)
        #expect(abs(dense.length - oval.length) < 1e-6)
        for node in dense.nodes {
            #expect(try #require(oval.nearest(to: node.anchor)).distance < 0.01)
        }
    }

    @Test func splittingClosedPathOpensIt() {
        let parts = square.splitting(atNode: 2)
        #expect(parts.count == 1)
        #expect(!parts[0].closed)
        #expect(parts[0].nodes.count == 5)
        #expect(parts[0].nodes.first?.anchor == parts[0].nodes.last?.anchor)
    }

    @Test func splitThenJoinRestoresLength() {
        let open = PathData(points: [.zero, Vec2(10, 0), Vec2(20, 5), Vec2(30, 5)])
        let parts = open.splitting(atNode: 2)
        #expect(parts.count == 2)
        let joined = parts[0].joined(with: parts[1])
        #expect(abs(joined.length - open.length) < 1e-9)
        #expect(joined.nodes.count == 4)
    }

    @Test func joiningEndsThatMeetCloses() {
        let a = PathData(points: [.zero, Vec2(10, 0), Vec2(10, 10)])
        let b = PathData(points: [Vec2(10, 10), Vec2(0, 10), .zero])
        let joined = a.joined(with: b)
        #expect(joined.closed)
        #expect(joined.nodes.count == 4)
    }

    @Test func removingNodesKeepsAtLeastTwo() {
        let result = square.removingNodes([0, 1, 2, 3])
        #expect(result.nodes.count == 2)
        #expect(!result.closed)
    }

    @Test func convertingCornerAndSmooth() {
        let smooth = square.convertingNode(1, handle: nil)
        #expect(smooth.nodes[1].hasInPoint && smooth.nodes[1].hasOutPoint)
        #expect(!smooth.nodes[1].isCorner)
        #expect(smooth.convertingNode(1, handle: nil).nodes[1].isCorner)
    }
}

@Suite struct ShapeTests {
    @Test func ovalApproximatesCircle() {
        let circle = PathData.oval(in: Rect(x: -50, y: -50, width: 100, height: 100))
        for segment in circle.segments {
            for i in 0...10 {
                #expect(abs(segment.point(at: Double(i) / 10).length - 50) < 0.02)
            }
        }
    }

    @Test func roundedRectangleStaysInsideRect() throws {
        let rect = Rect(x: 0, y: 0, width: 100, height: 40)
        let path = PathData.roundedRectangle(rect, cornerRadius: 500)
        let bounds = try #require(path.bounds)
        #expect(abs(bounds.width - 100) < 1e-9 && abs(bounds.height - 40) < 1e-9)
        #expect(PathData.roundedRectangle(rect, cornerRadius: 0).nodes.count == 4)
    }

    @Test func polygonAndStarNodeCounts() {
        #expect(PathData.polygon(center: .zero, vertex: Vec2(10, 0), sides: 7).nodes.count == 7)
        #expect(PathData.star(center: .zero, tip: Vec2(10, 0), points: 5, innerRatio: 0.5).nodes.count == 10)
    }

    @Test func starSnapsToAlignedRatio() {
        let kappa = 2 * Double.pi / 5
        let optimal = cos(kappa) / cos(kappa / 2)
        #expect(PathData.starRatio(optimal * 1.03, points: 5) == optimal)
        #expect(PathData.starRatio(0.8, points: 5) == 0.8)
    }

    @Test func spiralEndsAtDragPoint() throws {
        let path = PathData.spiral(center: Vec2(100, 100), end: Vec2(180, 100), decay: 80)
        #expect(path.nodes.count == 21)
        let end = try #require(path.nodes.last).anchor
        #expect(abs(end.distance(to: Vec2(100, 100)) - 80) < 1e-6)
    }

    @Test func squareConstraintKeepsDirection() {
        let rect = PathData.dragRect(from: Vec2(10, 10), to: Vec2(0, 40), square: true)
        #expect(rect == Rect(x: -20, y: 10, width: 30, height: 30))
    }
}

@Suite struct CurveFitTests {
    @Test func fitsACircleWithinTolerance() throws {
        let points = (0...120).map { Vec2.polar(radius: 100, angle: Double($0) / 120 * 2 * .pi) }
        let path = try #require(CurveFit.smoothPath(for: points, error: 1, attemptToClose: true))
        #expect(path.closed)
        #expect(path.nodes.count < 20)
        for p in points {
            #expect(try #require(path.nearest(to: p)).distance <= 1.05)
        }
    }

    @Test func straightStrokeBecomesOneSegment() {
        let points = (0...50).map { Vec2(Double($0), Double($0) * 2) }
        #expect(CurveFit.segments(for: points, error: 0.5).count == 1)
    }

    @Test func degenerateInput() {
        #expect(CurveFit.smoothPath(for: [], error: 1, attemptToClose: true) == nil)
        #expect(CurveFit.smoothPath(for: [Vec2(1, 1), Vec2(1, 1)], error: 1, attemptToClose: false) == nil)
    }
}
