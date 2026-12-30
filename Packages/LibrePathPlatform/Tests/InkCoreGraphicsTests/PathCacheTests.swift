import CoreGraphics
import InkCoreGraphics
import InkGeometry
import Testing

/// Built paths are kept between tiles, and must follow every edit.
@Suite struct PathCacheTests {
    private func squares(_ count: Int) -> [PathData] {
        (0..<count).map { .rectangle(Rect(x: Double($0) * 10, y: 0, width: 8, height: 8)) }
    }

    @Test func anEditedShapeIsBuiltAgain() {
        var paths = squares(100)
        let first = CGPath.make(paths)
        #expect(CGPath.make(paths) === first)
        paths[0].nodes[0] = BezierNode(Vec2(-50, 0))
        #expect(CGPath.make(paths).boundingBoxOfPath.minX == -50)
        #expect(first.boundingBoxOfPath.minX == 0)
    }

    @Test func aLongContourIsFoundByItsNodes() {
        var path = PathData(points: (0..<200).map { Vec2(Double($0), Double($0 % 7)) })
        let open = CGPath.make([path])
        #expect(CGPath.make([path]) === open)
        path.closed = true
        #expect(CGPath.make([path]) != open)
    }
}
