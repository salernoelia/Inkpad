import Foundation
@testable import InkGeometry
import Testing

/// Bounds are kept once worked out, and must never outlive what they measured.
@Suite struct BoundsCacheTests {
    @Test func editsForgetTheBounds() {
        var path = PathData.rectangle(Rect(x: 0, y: 0, width: 10, height: 10))
        #expect(path.bounds == Rect(x: 0, y: 0, width: 10, height: 10))
        let copy = path
        path.nodes[2] = BezierNode(Vec2(20, 30))
        #expect(path.bounds == Rect(x: 0, y: 0, width: 20, height: 30))
        #expect(copy.bounds == Rect(x: 0, y: 0, width: 10, height: 10))
        // Not shared any more, so this goes the other way through the cache.
        path.nodes[2] = BezierNode(Vec2(40, 30))
        #expect(path.bounds == Rect(x: 0, y: 0, width: 40, height: 30))
        path.nodes = [BezierNode(Vec2(5, 5))]
        #expect(path.bounds == Rect(x: 5, y: 5, width: 0, height: 0))
        path.nodes = []
        #expect(path.bounds == nil)
    }

    @Test func closingForgetsTheBounds() {
        var path = PathData(nodes: [
            BezierNode(inPoint: Vec2(0, -30), anchor: Vec2(0, 0), outPoint: Vec2(0, 0)),
            BezierNode(inPoint: Vec2(10, 0), anchor: Vec2(10, 0), outPoint: Vec2(10, -30)),
        ])
        #expect(path.bounds == Rect(x: 0, y: 0, width: 10, height: 0))
        path.closed = true
        #expect((path.bounds?.minY ?? 0) < -20)
    }

    @Test func documentsHoldOnlyNodesAndClosed() throws {
        let path = PathData.oval(in: Rect(x: 0, y: 0, width: 10, height: 10))
        _ = path.bounds
        let data = try JSONEncoder().encode(path)
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(Set(object.keys) == ["nodes", "closed"])
        let read = try JSONDecoder().decode(PathData.self, from: data)
        #expect(read == path && read.hashValue == path.hashValue && read.bounds == path.bounds)
    }
}

/// Bounds handed on to a moved or resized copy instead of being worked out again.
@Suite struct CarriedBoundsTests {
    private let curved = PathData(nodes: [
        BezierNode(inPoint: Vec2(-3.7, 11.2), anchor: Vec2(1.3, 2.9), outPoint: Vec2(40.1, -17.3)),
        BezierNode(inPoint: Vec2(61.9, 33.3), anchor: Vec2(29.7, 41.1), outPoint: Vec2(-8.9, 55.5)),
        BezierNode(inPoint: Vec2(-21.1, 8.8), anchor: Vec2(-4.4, 27.6), outPoint: Vec2(0.7, 1.1)),
    ], closed: true)

    @Test(arguments: [
        Transform.translation(1234.567, -0.001), .scale(3.3, 0.07), .scale(-2, 1), .scale(1.7, -1.3, around: Vec2(9, 9)),
        .rotation(0.7),
    ])
    func aCopyHasTheBoundsItWouldWorkOut(transform: Transform) throws {
        _ = curved.bounds
        let carried = try #require(curved.transformed(transform).bounds)
        let fresh = try #require(PathData(nodes: curved.transformed(transform).nodes, closed: true).bounds)
        #expect(abs(carried.minX - fresh.minX) < 1e-9)
        #expect(abs(carried.minY - fresh.minY) < 1e-9)
        #expect(abs(carried.maxX - fresh.maxX) < 1e-9)
        #expect(abs(carried.maxY - fresh.maxY) < 1e-9)
    }

    @Test(arguments: [FillRule.nonZero, .evenOdd])
    func leavingOutContoursChangesNoFill(rule: FillRule) {
        let paths = [curved, curved.transformed(.translation(25, 10)), curved.transformed(.translation(-60, 0))]
        for step in 0..<2000 {
            let point = Vec2(Double(step * 37 % 200) - 90, Double(step * 53 % 100) - 30)
            var winding = 0
            var crossings = 0
            for path in paths {
                let found = PathData.winding(of: point, in: path.flattened(tolerance: 0.1))
                winding += found.winding
                crossings += found.crossings
            }
            let long = rule == .evenOdd ? crossings % 2 != 0 : winding != 0
            #expect(PathData.contains(point, paths: paths, fillRule: rule) == long)
        }
    }
}
