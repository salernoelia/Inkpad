import Foundation
import Testing
@testable import InkGeometry

@Suite struct RegionFinderTests {
    private func line(_ from: Vec2, _ to: Vec2, gap: Double = 0) -> RegionFinder.Line {
        RegionFinder.Line(.line(from: from, to: to), gap: gap)
    }

    /// Two horizontal and two vertical lines crossing with their ends sticking out.
    private var hash: [RegionFinder.Line] {
        [line(Vec2(0, 20), Vec2(100, 20)), line(Vec2(0, 80), Vec2(100, 80)),
         line(Vec2(20, 0), Vec2(20, 100)), line(Vec2(80, 0), Vec2(80, 100))]
    }

    @Test func crossingLinesCloseAnAreaBetweenThem() throws {
        let region = try #require(RegionFinder(lines: hash).region(at: Vec2(50, 50)))
        #expect(region.outer.closed)
        #expect(region.outer.nodes.count == 4)
        #expect(region.outer.bounds == Rect(x: 20, y: 20, width: 60, height: 60))
        #expect(region.lines == [0, 1, 2, 3])
        #expect(region.holes.isEmpty)
    }

    @Test func openGroundIsNoArea() {
        let finder = RegionFinder(lines: hash)
        #expect(finder.region(at: Vec2(50, 10)) == nil)
        #expect(finder.region(at: Vec2(500, 500)) == nil)
    }

    @Test func smallGapsStillClose() throws {
        // A square drawn as four strokes that stop just short of each other.
        func sides(_ gap: Double) -> [RegionFinder.Line] {
            [line(Vec2(0, 0), Vec2(97, 0), gap: gap), line(Vec2(100, 0), Vec2(100, 97), gap: gap),
             line(Vec2(100, 100), Vec2(3, 100), gap: gap), line(Vec2(0, 100), Vec2(0, 3), gap: gap)]
        }
        #expect(RegionFinder(lines: sides(0)).region(at: Vec2(50, 50)) == nil)
        let region = try #require(RegionFinder(lines: sides(6)).region(at: Vec2(50, 50)))
        #expect(abs(region.outer.bounds!.width - 100) < 0.1)
        #expect(abs(region.outer.bounds!.height - 100) < 0.1)
    }

    @Test func curvesStayCurves() throws {
        let circle = PathData.oval(in: Rect(x: 0, y: 0, width: 100, height: 100))
        let finder = RegionFinder(lines: [RegionFinder.Line(circle), line(Vec2(50, -10), Vec2(50, 110))])
        let half = try #require(finder.region(at: Vec2(25, 50)))
        #expect(!half.contains(Vec2(75, 50)))
        #expect(half.contains(Vec2(2, 50)))
        // The arc is the circle itself, not a polygon round it.
        #expect(half.outer.nodes.count <= 4)
        for i in 0..<half.outer.segmentCount {
            let s = half.outer.segment(i)
            guard !s.isStraight else { continue }
            #expect(abs(s.point(at: 0.5).distance(to: Vec2(50, 50)) - 50) < 0.1)
        }
    }

    @Test func shapesInsideAreHoles() throws {
        let outer = PathData.roundedRectangle(Rect(x: 0, y: 0, width: 100, height: 100), cornerRadius: 0)
        let inner = PathData.oval(in: Rect(x: 30, y: 30, width: 40, height: 40))
        let finder = RegionFinder(lines: [RegionFinder.Line(outer), RegionFinder.Line(inner)])
        let ring = try #require(finder.region(at: Vec2(10, 10)))
        #expect(ring.holes.count == 1)
        #expect(!ring.contains(Vec2(50, 50)))
        let middle = try #require(finder.region(at: Vec2(50, 50)))
        #expect(middle.holes.isEmpty)
        #expect(middle.outer.bounds == Rect(x: 30, y: 30, width: 40, height: 40))
    }

    @Test func aStrayTailDoesNotDentTheArea() throws {
        var lines = hash
        lines.append(line(Vec2(20, 50), Vec2(45, 50)))
        let region = try #require(RegionFinder(lines: lines).region(at: Vec2(50, 40)))
        #expect(region.outer.nodes.count <= 5)
        #expect(region.outer.bounds == Rect(x: 20, y: 20, width: 60, height: 60))
    }

    /// Spirals winding opposite ways cut each other into many small cells, the
    /// case the fill tool is for.
    @Test func crossingSpiralsFallIntoCells() throws {
        let one = PathData.spiral(center: Vec2(0, 0), end: Vec2(200, 0), decay: 80)
        var two = one
        two.nodes = one.nodes.map { $0.transformed(.scale(1, -1)) }
        let finder = RegionFinder(lines: [RegionFinder.Line(one, gap: 1), RegionFinder.Line(two, gap: 1)])
        var cells: [RegionFinder.Region] = []
        for x in stride(from: -200.0, through: 200, by: 7) {
            for y in stride(from: -200.0, through: 200, by: 7) {
                let point = Vec2(x, y)
                guard !cells.contains(where: { $0.contains(point) }), let cell = finder.region(at: point) else { continue }
                // A point right on the outline may land either side of it.
                #expect(cell.contains(point) || cell.outer.nearest(to: point)!.point.distance(to: point) < 0.1)
                #expect(cell.outer.closed && cell.outer.isFinite)
                cells.append(cell)
            }
        }
        #expect(cells.count >= 6)
        #expect(cells.contains { $0.lines == [0, 1] })
    }
}
