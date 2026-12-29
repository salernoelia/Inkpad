import Foundation
import InkGeometry
import Testing
@testable import InkTrace

private typealias RGB = (UInt8, UInt8, UInt8)
private let white: RGB = (255, 255, 255), black: RGB = (0, 0, 0), red: RGB = (220, 30, 40), blue: RGB = (20, 60, 200)

/// Draws with soft edges: `paint` says what is at a point, asked 16 times for each pixel.
private func picture(_ width: Int, _ height: Int, _ paint: (Double, Double) -> RGB?) -> PixelBuffer {
    var rgba: [UInt8] = []
    for y in 0..<height {
        for x in 0..<width {
            var sum = (0.0, 0.0, 0.0, 0.0)
            for i in 0..<16 {
                let px = Double(x) + (Double(i % 4) + 0.5) / 4, py = Double(y) + (Double(i / 4) + 0.5) / 4
                if let c = paint(px, py) { sum = (sum.0 + Double(c.0), sum.1 + Double(c.1), sum.2 + Double(c.2), sum.3 + 1) }
            }
            let n = max(1, sum.3)
            rgba += [UInt8(sum.0 / n), UInt8(sum.1 / n), UInt8(sum.2 / n), UInt8(sum.3 / 16 * 255)]
        }
    }
    return PixelBuffer(width: width, height: height, rgba: rgba)
}

private func options(_ change: (inout TraceOptions) -> Void = { _ in }) -> TraceOptions {
    var o = TraceOptions()
    change(&o)
    return o
}

@Suite struct TracerTests {
    @Test func aCheckerboardComesOutExact() async throws {
        let image = picture(80, 80) { (Int($0 / 20) + Int($1 / 20)) % 2 == 0 ? red : blue }
        let result = try #require(await Tracer().trace(image, options { $0.colors = 2; $0.abuts = true }))
        #expect(result.layers.count == 2)
        for layer in result.layers {
            #expect(layer.contours.count == 8)
            for contour in layer.contours {
                #expect(contour.nodes.count == 4)
                for node in contour.nodes {
                    #expect(node.anchor.x.truncatingRemainder(dividingBy: 20) == 0)
                    #expect(node.anchor.y.truncatingRemainder(dividingBy: 20) == 0)
                }
            }
        }
        let colors = Set(result.layers.map(\.color))
        #expect(colors.contains(TraceColor(red: 220 / 255, green: 30 / 255, blue: 40 / 255)))
    }

    @Test func aCircleNeedsFewCurvesAndStaysRound() async throws {
        let image = picture(200, 200) { hypot($0 - 100, $1 - 100) < 70 ? black : white }
        let result = try #require(await Tracer().trace(image, options { $0.ignoresWhite = true }))
        #expect(result.layers.count == 1)
        let circle = try #require(result.layers.first?.contours.first)
        #expect(result.layers[0].contours.count == 1)
        #expect((2...8).contains(circle.nodes.count))
        for point in circle.flattened(tolerance: 0.05) {
            #expect(abs(point.distance(to: Vec2(100, 100)) - 70) < 1)
        }
    }

    @Test func aTurnedSquareKeepsItsFourCorners() async throws {
        let a = 0.3
        let image = picture(200, 200) { x, y in
            let dx = x - 100, dy = y - 100
            return max(abs(dx * cos(a) + dy * sin(a)), abs(dy * cos(a) - dx * sin(a))) < 55 ? black : white
        }
        let result = try #require(await Tracer().trace(image, options { $0.ignoresWhite = true }))
        let square = try #require(result.layers.first?.contours.first)
        #expect(square.nodes.count == 4)
        for i in 0..<square.segmentCount { #expect(square.segment(i).isStraight) }
        for node in square.nodes { #expect(abs(node.anchor.distance(to: Vec2(100, 100)) - 55 * 2.0.squareRoot()) < 1.5) }
    }

    @Test func softEdgesMakeNoColoursOfTheirOwn() async throws {
        // Grey is a colour of this image, but not of the black ring's edge.
        let image = picture(160, 100) { x, y in
            x > 120 ? (128, 128, 128) : hypot(x - 55, y - 50) < 35 ? black : white
        }
        let result = try #require(await Tracer().trace(image, options()))
        #expect(result.layers.count == 3)
        #expect(result.layers.allSatisfy { $0.contours.count <= 2 })
    }

    @Test func thinLinesSurvive() async throws {
        let image = picture(120, 120) { x, y in abs(x - y) < 1.4 ? black : white }
        let result = try #require(await Tracer().trace(image, options { $0.ignoresWhite = true }))
        #expect(result.layers.count == 1)
        #expect(result.layers[0].contours.count == 1)
        #expect(result.layers[0].contours[0].bounds!.width > 115)
    }

    @Test func neighboursShareTheirEdges() async throws {
        let image = picture(150, 150) { x, y in
            x + 12 * sin(y / 15) < 60 ? red : y > 80 ? blue : (240, 200, 20)
        }
        let result = try #require(await Tracer().trace(image, options { $0.abuts = true }))
        #expect(result.layers.count == 3)
        // Every curve that is not on the frame is there twice, once each way.
        func key(_ s: BezierSegment) -> [Double] { [s.p0, s.c1, s.c2, s.p1].flatMap { [$0.x, $0.y] } }
        let segments = result.layers.flatMap { $0.contours.flatMap { path in (0..<path.segmentCount).map(path.segment) } }
        let all = Set(segments.map(key))
        for s in segments {
            let isFrame = [0, 150].contains { edge in (s.p0.x == edge && s.p1.x == edge) || (s.p0.y == edge && s.p1.y == edge) }
            #expect(isFrame || all.contains(key(s.reversed())))
        }
    }

    @Test func stackedShapesReachUnderEachOther() async throws {
        let image = picture(150, 150) { x, y in hypot(x - 75, y - 75) < 40 ? red : blue }
        let result = try #require(await Tracer().trace(image, options()))
        #expect(result.layers.count == 2)
        let (back, front) = (result.layers[0], result.layers[1])
        for i in 0..<60 {
            let angle = Double(i) / 60 * 2 * .pi
            let edge = Vec2(75, 75) + Vec2(cos(angle), sin(angle)) * 39
            #expect(PathData.contains(edge, paths: back.contours, fillRule: .nonZero))
            #expect(PathData.contains(edge - Vec2(cos(angle), sin(angle)), paths: front.contours, fillRule: .nonZero))
        }
    }

    @Test func specksJoinTheirSurroundings() async throws {
        let image = picture(100, 100) { x, y in
            (Int(x) % 20 == 5 && Int(y) % 20 == 5) || (x > 40 && x < 70 && y > 42 && y < 64) ? black : white
        }
        let result = try #require(await Tracer().trace(image, options { $0.ignoresWhite = true }))
        #expect(result.layers[0].contours.count == 1)
        let all = try #require(await Tracer().trace(image, options { $0.ignoresWhite = true; $0.specks = 0 }))
        #expect(all.layers[0].contours.count > 10)
    }

    @Test func seeThroughPartsStayEmpty() async throws {
        let image = picture(100, 100) { x, y in x < 50 ? red : nil }
        let result = try #require(await Tracer().trace(image, options()))
        #expect(result.layers.count == 1)
        #expect(result.layers[0].contours[0].bounds!.maxX <= 50.5)
        let nothing = picture(20, 20) { _, _ in nil }
        #expect(await Tracer().trace(nothing, options()) == nil)
    }

    @Test func tracingAgainGivesTheSame() async throws {
        var seed: UInt64 = 7
        let noise = (0..<(90 * 90 * 4)).map { i -> UInt8 in
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return i % 4 == 3 ? 255 : UInt8(truncatingIfNeeded: seed >> 40)
        }
        let image = PixelBuffer(width: 90, height: 90, rgba: noise)
        let tracer = Tracer()
        for preset in TracePreset.allCases {
            let first = await tracer.trace(image, preset.options)
            #expect(first != nil)
            #expect(await Tracer().trace(image, preset.options) == first)
        }
        // Kept steps give what starting over gives.
        let changed = options { $0.detail = 20; $0.specks = 40 }
        _ = await tracer.trace(image, options())
        #expect(await tracer.trace(image, changed) == Tracer().trace(image, changed))
    }

    @Test func aCancelledTraceStops() async {
        let image = picture(300, 300) { x, y in Int(x / 3 + y / 5) % 2 == 0 ? red : blue }
        let task = Task { () -> (TraceResult?, Duration) in
            let start = ContinuousClock.now
            withUnsafeCurrentTask { $0?.cancel() }
            return (await Tracer().trace(image, TraceOptions()), ContinuousClock.now - start)
        }
        let (result, time) = await task.value
        #expect(result == nil)
        #expect(time < .milliseconds(200))
    }

    @Test func sizeOfTheCopyHardlyMatters() async throws {
        func blob(_ size: Int) -> PixelBuffer {
            let s = Double(size)
            return picture(size, size) { x, y in
                hypot(x / s - 0.5, y / s - 0.5) < 0.3 + 0.05 * sin(atan2(y / s - 0.5, x / s - 0.5) * 5) ? black : white
            }
        }
        let small = try #require(await Tracer().trace(blob(150), options { $0.ignoresWhite = true }))
        let large = try #require(await Tracer().trace(blob(300), options { $0.ignoresWhite = true }))
        let a = small.layers[0].contours[0].bounds!, b = large.layers[0].contours[0].bounds!
        #expect(abs(a.width / 150 - b.width / 300) < 0.01)
    }
}
