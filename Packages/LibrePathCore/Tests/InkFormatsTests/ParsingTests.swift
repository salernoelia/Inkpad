import Foundation
import InkFormats
import InkGeometry
import InkModel
import Testing

private func node(_ inPoint: (Double, Double), _ anchor: (Double, Double), _ outPoint: (Double, Double)) -> BezierNode {
    BezierNode(inPoint: Vec2(inPoint.0, inPoint.1), anchor: Vec2(anchor.0, anchor.1), outPoint: Vec2(outPoint.0, outPoint.1))
}

private func corner(_ x: Double, _ y: Double) -> BezierNode { BezierNode(Vec2(x, y)) }

private func one(_ d: String, sourceLocation: SourceLocation = #_sourceLocation) -> PathData {
    let paths = SVGPathParser.parse(d)
    #expect(paths.count == 1, "\(paths.count) subpaths", sourceLocation: sourceLocation)
    return paths.first ?? PathData()
}

private func expectNodes(_ path: PathData, _ expected: [BezierNode], sourceLocation: SourceLocation = #_sourceLocation) {
    #expect(path.nodes.count == expected.count, "\(path.nodes)", sourceLocation: sourceLocation)
    for (a, b) in zip(path.nodes, expected) {
        expectClose(a.inPoint, b.inPoint, sourceLocation: sourceLocation)
        expectClose(a.anchor, b.anchor, sourceLocation: sourceLocation)
        expectClose(a.outPoint, b.outPoint, sourceLocation: sourceLocation)
    }
}

@Suite struct PathParsingTests {
    @Test func absoluteAndRelativeLines() {
        let expected = [corner(10, 20), corner(40, 20), corner(40, 60), corner(5, 5)]
        expectNodes(one("M10 20 L40 20 L40 60 L5 5"), expected)
        expectNodes(one("m10 20 l30 0 l0 40 l-35 -55"), expected)
    }

    @Test func horizontalAndVerticalLines() {
        let expected = [corner(10, 20), corner(40, 20), corner(40, 60), corner(15, 60), corner(15, 10)]
        expectNodes(one("M10 20 H40 V60 H15 V10"), expected)
        expectNodes(one("M10 20 h30 v40 h-25 v-50"), expected)
        // Repeated arguments draw one line each.
        expectNodes(one("M0 0 H10 20"), [corner(0, 0), corner(10, 0), corner(20, 0)])
    }

    @Test func extraMoveArgumentsAreLines() {
        expectNodes(one("M1 2 3 4 5 6"), [corner(1, 2), corner(3, 4), corner(5, 6)])
        expectNodes(one("m1 2 3 4 5 6"), [corner(1, 2), corner(4, 6), corner(9, 12)])
    }

    @Test func cubicCurves() {
        let expected = [node((0, 0), (0, 0), (10, 20)), node((30, 40), (50, 60), (50, 60))]
        expectNodes(one("M0 0 C10 20 30 40 50 60"), expected)
        expectNodes(one("M0 0 c10 20 30 40 50 60"), expected)
        // Relative offsets are from the start of each curve.
        expectNodes(one("M10 10 c1 2 3 4 5 6 1 1 2 2 3 3"), [
            node((10, 10), (10, 10), (11, 12)), node((13, 14), (15, 16), (16, 17)), node((17, 18), (18, 19), (18, 19)),
        ])
    }

    @Test func smoothCubicReflectsTheLastControlPoint() {
        let expected = [
            node((0, 0), (0, 0), (0, 10)), node((10, 10), (10, 0), (10, -10)), node((20, -10), (20, 0), (20, 0)),
        ]
        expectNodes(one("M0 0 C0 10 10 10 10 0 S20 -10 20 0"), expected)
        expectNodes(one("M0 0 c0 10 10 10 10 0 s10 -10 10 0"), expected)
        // Without a previous curve the first control point is the current point.
        expectNodes(one("M0 0 L10 0 S20 10 30 0"), [
            corner(0, 0), node((10, 0), (10, 0), (10, 0)), node((20, 10), (30, 0), (30, 0)),
        ])
    }

    @Test func quadraticCurvesBecomeCubics() {
        // Control points lie two thirds of the way to the quadratic control.
        let expected = [node((0, 0), (0, 0), (10, 20)), node((20, 20), (30, 0), (30, 0))]
        expectNodes(one("M0 0 Q15 30 30 0"), expected)
        expectNodes(one("M0 0 q15 30 30 0"), expected)
    }

    @Test func smoothQuadraticReflectsTheQuadraticControl() {
        // The reflected control is (45, -30).
        let expected = [
            node((0, 0), (0, 0), (10, 20)), node((20, 20), (30, 0), (40, -20)), node((50, -20), (60, 0), (60, 0)),
        ]
        expectNodes(one("M0 0 Q15 30 30 0 T60 0"), expected)
        expectNodes(one("M0 0 q15 30 30 0 t30 0"), expected)
        // Without a previous quadratic it degenerates to a straight curve.
        expectNodes(one("M0 0 T30 0"), [node((0, 0), (0, 0), (0, 0)), node((10, 0), (30, 0), (30, 0))])
    }

    @Test func semicircularArc() {
        let k = 5 * PathData.circleFactor
        let expected = [
            node((0, 0), (0, 0), (0, -k)), node((5 - k, -5), (5, -5), (5 + k, -5)), node((10, -k), (10, 0), (10, 0)),
        ]
        expectNodes(one("M0 0 A5 5 0 0 1 10 0"), expected)
        expectNodes(one("M0 0 a5 5 0 0 1 10 0"), expected)
        // The flags need no separators.
        expectNodes(one("M0 0a5 5 0 0110 0"), expected)
        // Radii that cannot span the distance are scaled up.
        expectNodes(one("M0 0 A1 1 0 0 1 10 0"), expected)
    }

    @Test func arcFlagsChooseTheSide() {
        let h = 75.0.squareRoot()
        // Small and large arcs of radius 10 over a chord of 10, on either side.
        expectClose(one("M0 0 A10 10 0 0 1 10 0").bounds, Rect(x: 0, y: h - 10, width: 10, height: 10 - h), 0.01)
        expectClose(one("M0 0 A10 10 0 0 0 10 0").bounds, Rect(x: 0, y: 0, width: 10, height: 10 - h), 0.01)
        expectClose(one("M0 0 A10 10 0 1 1 10 0").bounds, Rect(x: -5, y: -h - 10, width: 20, height: h + 10), 0.01)
        expectClose(one("M0 0 A10 10 0 1 0 10 0").bounds, Rect(x: -5, y: 0, width: 20, height: h + 10), 0.01)
    }

    @Test func rotatedEllipticalArc() {
        // Turned a quarter turn, the 10 by 5 ellipse is 5 wide and 10 tall.
        let path = one("M0 0 A10 5 90 0 1 10 0")
        expectClose(path.bounds, Rect(x: 0, y: -10, width: 10, height: 10), 0.01)
        expectClose(path.nodes.last!.anchor, Vec2(10, 0))
    }

    @Test func degenerateArcs() {
        expectNodes(one("M0 0 A0 5 0 0 1 10 0"), [corner(0, 0), corner(10, 0)])
        expectNodes(one("M0 0 A5 5 0 0 1 0 0 L1 1"), [corner(0, 0), corner(1, 1)])
    }

    @Test func closingMergesTheReturnToTheStart() {
        let square = one("M0 0 L10 0 L10 10 L0 0 Z")
        #expect(square.closed)
        expectNodes(square, [corner(0, 0), corner(10, 0), corner(10, 10)])
        #expect(one("M0 0 L10 0 L10 10 z").nodes.count == 3)
        // A closing curve keeps its handle on the first node.
        expectNodes(one("M0 0 L10 0 C10 5 5 5 0 0 Z"), [node((5, 5), (0, 0), (0, 0)), node((10, 0), (10, 0), (10, 5))])
    }

    @Test func subpaths() {
        let paths = SVGPathParser.parse("M0 0 L10 0 Z l5 5 M20 20 L30 30")
        #expect(paths.map(\.closed) == [true, false, false])
        // Drawing after a close starts where the closed subpath started.
        expectNodes(paths[1], [corner(0, 0), corner(5, 5)])
        // A relative move after a close is relative to that start as well.
        expectNodes(SVGPathParser.parse("M10 10 h5 z m1 1 h1")[1], [corner(11, 11), corner(12, 11)])
    }

    @Test func loneMoves() {
        #expect(SVGPathParser.parse("M220.623+486.97").first?.nodes == [corner(220.623, 486.97)])
        #expect(SVGPathParser.parse("M1 1 M2 2 L3 3 M4 4").count == 1)
        #expect(SVGPathParser.parse("M1 1 M2 2 L3 3 M4 4", keepingEmptySubpaths: true).count == 3)
    }

    @Test func compactNumberSyntax() {
        expectNodes(one("M20+20L380-20L1.5.5,1e1-2E-1"), [
            corner(20, 20), corner(380, -20), corner(1.5, 0.5), corner(10, -0.2),
        ])
    }

    @Test(arguments: [
        ("", 0), ("   ", 0), ("L10 10", 0), ("10 10", 0), ("M", 0), ("M10", 0),
        ("M0 0 L5 5 L garbage", 2), ("M0 0 L5 5 X 9 9", 2), ("M0 0 L5 5 L1e999 0", 2),
        ("M0 0 L5 5 Z 7 7", 2), ("M0 0 L5 5 A5 5 0 2 1 1 1", 2), ("M0 0 L5 5 L1e300 1", 2),
    ])
    func errorsKeepWhatCameBefore(d: String, nodes: Int) {
        #expect(SVGPathParser.parse(d).reduce(0) { $0 + $1.nodes.count } == nodes)
    }
}

@Suite struct TransformParsingTests {
    private func map(_ s: String, _ p: Vec2 = Vec2(1, 2)) -> Vec2 { SVGTransformParser.parse(s).apply(p) }

    @Test func singleFunctions() {
        expectClose(map("matrix(2 3 4 5 6 7)"), Vec2(2 + 8 + 6, 3 + 10 + 7))
        expectClose(map("translate(10)"), Vec2(11, 2))
        expectClose(map("translate(10, -5)"), Vec2(11, -3))
        expectClose(map("scale(3)"), Vec2(3, 6))
        expectClose(map("scale(3 4)"), Vec2(3, 8))
        expectClose(map("rotate(90)"), Vec2(-2, 1))
        expectClose(map("rotate(90, 1, 1)"), Vec2(0, 1))
        expectClose(map("skewX(45)"), Vec2(3, 2))
        expectClose(map("skewY(45)"), Vec2(1, 3))
    }

    @Test func listsApplyRightToLeft() {
        // Scale first, then translate.
        expectClose(map("translate(10 0) scale(2)"), Vec2(12, 4))
        expectClose(map("scale(2),translate(10 0)"), Vec2(22, 4))
        expectClose(map(" translate ( 1 , 1 )\n rotate(90) "), Vec2(-1, 2))
    }

    @Test(arguments: ["", "nonsense", "translate(", "translate()", "matrix(1 2 3)", "scale(1e999)", "rotate(1 2)",
                      "scale(NaN)", "foo(1)"])
    func unusableInputIsIgnored(_ source: String) {
        #expect(SVGTransformParser.parse(source).isIdentity)
    }
}

@Suite struct ValueParsingTests {
    @Test func colours() {
        #expect(SVGValues.color("#f80") == rgb(255, 136, 0))
        #expect(SVGValues.color("#FF8000") == rgb(255, 128, 0))
        #expect(SVGValues.color("#ff800040") == rgb(255, 128, 0, Double(0x40) / 255))
        #expect(SVGValues.color(" rgb(255, 128, 0) ") == rgb(255, 128, 0))
        #expect(SVGValues.color("rgb(100%, 50%, 0%)") == InkColor(red: 1, green: 0.5, blue: 0))
        #expect(SVGValues.color("rgba(0,0,255,0.25)") == rgb(0, 0, 255, 0.25))
        #expect(SVGValues.color("hsl(120, 100%, 50%)") == rgb(0, 255, 0))
        #expect(SVGValues.color("transparent")?.alpha == 0)
    }

    @Test func namedColours() {
        #expect(SVGValues.color("CornflowerBlue") == rgb(0x64, 0x95, 0xed))
        #expect(SVGValues.color("green") == rgb(0, 128, 0))
        #expect(SVGValues.color("darkslategrey") == rgb(0x2f, 0x4f, 0x4f))
        #expect(SVGValues.color("rebeccapurple") == rgb(102, 51, 153))
    }

    @Test(arguments: ["", "#", "#12", "#12345", "#gggggg", "#123456789", "rgb(1,2)", "rgb(a,b,c)", "cmyk(0,0,0,0)",
                      "notacolour", "url(#a)"])
    func rejectsOtherColours(_ source: String) {
        #expect(SVGValues.color(source) == nil)
    }

    @Test func lengthsUseTheLegacyUnits() {
        func length(_ s: String) -> Double? { SVGValues.length(s, relativeTo: 200) }
        #expect(length("10") == 10)
        #expect(length(" 10pt ") == 10)
        #expect(length("10px") == 8)
        #expect(length("1in") == 72)
        #expect(abs(length("25.4mm")! - 72) < 0.001)
        #expect(abs(length("2.54cm")! - 72) < 0.001)
        #expect(length("2pc") == 24)
        #expect(length("25%") == 50)
        #expect(length("2em") == 24)
        #expect(length("1e2") == 100)
        #expect(length("abc") == nil)
        #expect(length("1e400") == nil)
    }

    @Test func imageHeaders() {
        #expect(ImageHeader(data: SampleImage.png)?.pixelSize == Size2(2, 3))
        #expect(ImageHeader(data: SampleImage.png)?.mimeType == "image/png")
        #expect(ImageHeader(data: SampleImage.gif)?.pixelSize == Size2(5, 7))
        #expect(ImageHeader(data: SampleImage.gif)?.mimeType == "image/gif")
        #expect(ImageHeader(data: SampleImage.jpeg)?.pixelSize == Size2(300, 200))
        #expect(ImageHeader(data: SampleImage.jpeg)?.mimeType == "image/jpeg")
        // A slice keeps its parent's indices.
        let padded = Data([0, 0, 0]) + SampleImage.jpeg
        #expect(ImageHeader(data: padded.dropFirst(3))?.pixelSize == Size2(300, 200))
    }

    @Test(arguments: [SampleImage.png, SampleImage.gif, SampleImage.jpeg])
    func truncatedImagesAreRejected(_ image: Data) {
        for length in 0..<min(image.count, 10) {
            #expect(ImageHeader(data: image.prefix(length)) == nil)
        }
        #expect(ImageHeader(data: Data("not an image".utf8)) == nil)
    }
}
