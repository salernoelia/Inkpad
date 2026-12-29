import InkEditing
import InkGeometry
import InkModel
import Testing

/// What the actions on picked points make of the paths.
@MainActor @Suite struct PointActionTests {
    private func open(_ points: [(Double, Double)]) -> Element {
        Fixture.path(points, closed: false)
    }

    /// The subject paths, without the two objects the fixture puts around them.
    private func paths(_ editor: Editor) -> [PathData] {
        editor.elements.dropFirst().dropLast().flatMap(\.contours)
    }

    private func anchors(_ path: PathData) -> [Vec2] { path.nodes.map(\.anchor) }

    // MARK: Connect

    @Test func connectingEndsOfTwoLinesMakesOneLine() {
        let editor = Fixture.picked([open([(50, 50), (100, 50)]), open([(120, 50), (170, 50)])],
                                    [(100, 50), (120, 50)])
        editor.run(.connectAnchors)
        #expect(paths(editor).count == 1)
        #expect(anchors(paths(editor)[0]) == [Vec2(50, 50), Vec2(100, 50), Vec2(120, 50), Vec2(170, 50)])
    }

    /// Whichever way round the two lines were drawn.
    @Test(arguments: [false, true], [false, true])
    func connectingWorksFromEitherDirection(firstBackwards: Bool, secondBackwards: Bool) {
        let first: [(Double, Double)] = [(50, 50), (100, 50)]
        let second: [(Double, Double)] = [(120, 50), (170, 50)]
        let editor = Fixture.picked([open(firstBackwards ? first.reversed() : first),
                                     open(secondBackwards ? second.reversed() : second)],
                                    [(100, 50), (120, 50)])
        editor.run(.connectAnchors)
        let path = paths(editor)[0]
        #expect(path.nodes.count == 4)
        #expect(anchors(path)[1...2].sorted { $0.x < $1.x } == [Vec2(100, 50), Vec2(120, 50)])
    }

    @Test func oneLooseEndClosesItsPath() {
        let editor = Fixture.picked([open([(50, 50), (120, 60), (160, 130)])], [(50, 50)])
        editor.run(.connectAnchors)
        #expect(paths(editor)[0].closed)
        #expect(paths(editor)[0].nodes.count == 3)
    }

    @Test func twoPointsInTheMiddleGetALineBetweenThem() {
        let editor = Fixture.picked([Fixture.quad], [(100, 100), (230, 210)])
        editor.run(.connectAnchors)
        #expect(paths(editor).count == 2)
        #expect(anchors(paths(editor)[1]) == [Vec2(100, 100), Vec2(230, 210)])
        #expect(!paths(editor)[1].closed)
        #expect(paths(editor)[0].nodes.count == 4, "the shape itself is left alone")
    }

    // MARK: Merge

    @Test func mergingNeighboursLeavesOnePointHalfway() {
        let editor = Fixture.picked([Fixture.quad], [(100, 100), (200, 120)])
        editor.run(.mergeAnchors)
        #expect(anchors(paths(editor)[0]) == [Vec2(150, 110), Vec2(230, 210), Vec2(80, 190)])
        #expect(editor.selection.nodes.count == 1)
    }

    @Test func mergingTwoEndsJoinsTheLinesHalfway() {
        let editor = Fixture.picked([open([(50, 50), (100, 50)]), open([(120, 70), (170, 70)])],
                                    [(100, 50), (120, 70)])
        editor.run(.mergeAnchors)
        #expect(paths(editor).count == 1)
        #expect(anchors(paths(editor)[0]) == [Vec2(50, 50), Vec2(110, 60), Vec2(170, 70)])
    }

    // MARK: Split and add

    @Test func splittingAtTwoPointsMakesTwoPieces() {
        let editor = Fixture.picked([Fixture.quad], [(100, 100), (230, 210)])
        editor.run(.splitAtAnchor)
        let pieces = paths(editor)
        #expect(pieces.count == 2)
        #expect(pieces.allSatisfy { !$0.closed && $0.nodes.count == 3 })
    }

    @Test func pointsAreAddedHalfwayAlongEveryPickedSegment() {
        let editor = Fixture.picked([Fixture.quad], [(100, 100), (200, 120), (230, 210)])
        editor.run(.insertAnchor)
        let path = paths(editor)[0]
        #expect(path.nodes.count == 6)
        #expect(anchors(path).contains(Vec2(150, 110)))
        #expect(anchors(path).contains(Vec2(215, 165)))
        #expect(editor.selection.nodes.count == 2, "the new ones are picked")
    }

    // MARK: Arrange

    @Test func pickedPointsAlignAmongThemselves() {
        let editor = Fixture.picked([Fixture.quad], [(100, 100), (200, 120)])
        editor.run(.alignTop)
        #expect(anchors(paths(editor)[0])[0].y == anchors(paths(editor)[0])[1].y)
        #expect(anchors(paths(editor)[0])[2] == Vec2(230, 210), "the others stay")
    }

    @Test func pickedPointsSpaceOutEvenly() {
        let editor = Fixture.picked([open([(50, 50), (60, 80), (150, 120)])], [(50, 50), (60, 80), (150, 120)])
        editor.run(.distributeH)
        #expect(anchors(paths(editor)[0]).map(\.x) == [50, 100, 150])
    }

    @Test func pickedPointsFlipAboutThemselvesRatherThanTheShape() {
        let editor = Fixture.picked([Fixture.quad], [(100, 100), (200, 120)])
        editor.run(.flipH)
        #expect(anchors(paths(editor)[0])[0] == Vec2(200, 100))
        #expect(anchors(paths(editor)[0])[1] == Vec2(100, 120))
    }

    // MARK: Delete and pick

    @Test func theDeleteKeyTakesPickedPointsNotTheirShape() {
        let editor = Fixture.picked([Fixture.quad], [(100, 100)])
        editor.perform(.delete)
        #expect(paths(editor)[0].nodes.count == 3)
    }

    @Test func selectAllPointsPicksThemAll() {
        let editor = Fixture.picked([Fixture.quad], [(100, 100)])
        editor.run(.selectAllAnchors)
        #expect(editor.selection.nodes.count == 4)
        #expect(!editor.isAvailable(.selectAllAnchors))
    }
}
