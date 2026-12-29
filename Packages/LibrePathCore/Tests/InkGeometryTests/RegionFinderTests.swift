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

@Suite struct RegionAreasTests {
    private func areas(_ paths: [PathData]) -> RegionFinder.Areas { RegionFinder(lines: paths.map { .init($0) }).areas() }

    private func area(_ paths: [PathData]) -> Double {
        paths.reduce(0) { sum, path in
            let points = path.flattened(tolerance: 0.01)
            return sum + zip(points, points.dropFirst() + [points[0]]).reduce(0) { $0 + $1.0.cross($1.1) } / 2
        }
    }

    private let left = PathData.oval(in: Rect(x: 0, y: 0, width: 100, height: 100))
    private let right = PathData.oval(in: Rect(x: 60, y: 0, width: 100, height: 100))

    @Test func twoCirclesMakeThreeAreas() {
        let found = areas([left, right])
        #expect(found.count == 3)
        for i in 0..<found.count {
            #expect(found.regions[i].contains(found.points[i]))
            #expect(found.index(at: found.points[i]) == i)
        }
        #expect(found.index(at: Vec2(-5, -5)) == nil)
    }

    @Test func mergingEverythingIsTheUnion() throws {
        let found = areas([left, right])
        let all = found.merged(Set(0..<found.count))
        #expect(all.count == 1)
        let parts = found.regions.reduce(0) { $0 + area([$1.outer]) }
        #expect(abs(area(all) - parts) < 1)
        // Only what bounds the union is left: the circles' own anchors on it and the two crossings.
        let nodes = try #require(all.first).nodes
        #expect(nodes.count == 8)
        for (i, node) in nodes.enumerated() {
            #expect(node.anchor.distance(to: nodes[(i + 1) % nodes.count].anchor) > 1)
            #expect(!node.anchor.approximatelyEquals(Vec2(100, 50)))
        }
    }

    @Test func mergingNeighboursLeavesNoAnchorsBehind() {
        // A square cut in half: together the halves are the square again.
        let square = PathData.rectangle(Rect(x: 0, y: 0, width: 100, height: 100))
        let found = areas([square, .line(from: Vec2(50, -20), to: Vec2(50, 120))])
        #expect(found.count == 2)
        let whole = found.merged([0, 1])
        #expect(whole.count == 1)
        #expect(whole[0].nodes.count == 4)
        #expect(found.merged([0])[0].nodes.count == 4)
    }

    @Test func aRingKeepsItsHoleUntilTheMiddleJoinsIt() {
        let outer = PathData.rectangle(Rect(x: 0, y: 0, width: 100, height: 100))
        let inner = PathData.rectangle(Rect(x: 30, y: 30, width: 40, height: 40))
        let found = areas([outer, inner])
        #expect(found.count == 2)
        let ring = found.index(at: Vec2(10, 10))!, middle = found.index(at: Vec2(50, 50))!
        #expect(found.merged([ring]).count == 2)
        #expect(abs(abs(area(found.merged([ring]))) - 8400) < 1)
        #expect(found.merged([ring, middle]).count == 1)
        #expect(found.merged([middle]).count == 1)
    }

    @Test func areasFurtherApartStaySeparateOutlines() {
        let found = areas([left, right])
        let ends = [found.index(at: Vec2(10, 50))!, found.index(at: Vec2(150, 50))!]
        #expect(found.merged(Set(ends)).count == 2)
    }
}
