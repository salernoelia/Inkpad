import Foundation
import InkGeometry
@testable import InkModel
import Testing

private let geometry = ElementGeometry(images: [:], textEngine: PlaceholderTextLayoutEngine())
private let box = Rect(x: 10, y: 20, width: 200, height: 80)

private func stack(_ kinds: Effect.Kind..., frame: Transform = .identity) -> EffectStack {
    EffectStack(kinds.map { Effect($0) }, frame: frame)
}

private func shape(_ path: PathData = .oval(in: box), _ effects: EffectStack? = nil) -> Element {
    Element(id: ElementID(1), content: .path(path, Style(fill: .color(.black), stroke: LineStyle(width: 2))), effects: effects)
}

/// Furthest any point of `path` is from the outline of `other`.
private func deviation(_ path: PathData, from other: [PathData]) -> Double {
    path.segments.flatMap { s in (0...8).map { s.point(at: Double($0) / 8) } }.map { p in
        other.compactMap { $0.nearest(to: p)?.distance }.min() ?? .infinity
    }.max() ?? 0
}

@Suite struct EffectTests {
    @Test func patternsBendWithTheirShape() {
        let id = PatternID.fresh()
        var geometry = geometry
        let tile = Element(id: ElementID(9), content: .path(.rectangle(Rect(x: 2, y: 2, width: 10, height: 10)), Style(fill: .color(.black))))
        geometry.patterns[id] = PatternTile(name: "Dots", elements: [tile], size: Size2(20, 20))
        var element = shape(.rectangle(box), stack(.warp(Warp(.flag, bend: 0.6))))
        element.style?.fill = .pattern(PatternFill(pattern: id))
        let bent = geometry.resolved(element)
        #expect(bent.style?.fill == nil)
        #expect((bent.style?.masked?.count ?? 0) >= 40)
        // Another look for the tile shows at once.
        geometry.patterns[id]?.elements = [tile, tile]
        #expect(geometry.resolved(element).style?.masked?.count == (bent.style?.masked?.count ?? 0) * 2)
        // A tile filled with itself comes to an end.
        geometry.patterns[id]?.elements = [element]
        #expect(geometry.resolved(element).style?.masked?.isEmpty == false)
    }

    @Test(arguments: WarpStyle.allCases) func restingWarpChangesNothing(_ style: WarpStyle) {
        let source = shape(.oval(in: box), stack(.warp(Warp(style, bend: 0))))
        var plain = source
        plain.effects = nil
        #expect(geometry.resolved(source) == plain)
    }

    @Test(arguments: WarpStyle.allCases) func outlinesFollowTheField(_ style: WarpStyle) throws {
        for axis in WarpAxis.allCases {
            for bend in [-0.8, 0.02, 0.6] {
                let warp = Warp(style, bend: bend, horizontal: 0.2, vertical: -0.3, axis: axis)
                let field = WarpField(warp, box: box)
                for path in [PathData.oval(in: box), .rectangle(box), .rectangle(box.insetBy(30, 15))] {
                    var resampler = PathResampler(tolerance: 0.1)
                    let bent = resampler.deform(path, by: field)
                    #expect(bent.isFinite)
                    #expect(bent.closed == path.closed)
                    // Walk the true image of the outline.
                    var worst = 0.0
                    for segment in path.segments {
                        for i in 0...40 {
                            let p = field.map(segment.point(at: Double(i) / 40))
                            worst = max(worst, bent.nearest(to: p)?.distance ?? .infinity)
                        }
                    }
                    #expect(worst < 0.2, "\(style) \(axis) \(bend)")
                }
            }
        }
    }

    @Test func originalNodesStayNodes() {
        var resampler = PathResampler(tolerance: 0.1)
        let path = PathData.oval(in: box)
        let field = WarpField(Warp(.flag, bend: 0.7), box: box)
        let bent = resampler.deform(path, by: field)
        for node in path.nodes {
            let target = field.map(node.anchor)
            let match = bent.nodes.first { $0.anchor.approximatelyEquals(target) }
            #expect(match != nil)
            if let match { #expect(Vec2.collinear(match.inPoint, match.anchor, match.outPoint, tolerance: 1e-2)) }
        }
    }

    @Test func straightLinesStayStraightWhereTheyCan() {
        var resampler = PathResampler(tolerance: 0.1)
        // Bulging only moves points up and down, so upright sides stay lines.
        let bent = resampler.deform(.rectangle(box), by: WarpField(Warp(.bulge, bend: 0.5), box: box))
        #expect(bent.segments.filter(\.isLine).count == 2)
    }

    @Test(arguments: [Transform.rotation(0.7), .scale(2, 2), .scale(-1, 1), .translation(30, -12)])
    func effectsTravelWithTheirObject(_ t: Transform) throws {
        var fine = geometry
        fine.tolerance = 0.01
        for kind in [Effect.Kind.warp(Warp(.arc, bend: 0.6)), .twirl(angle: 1), .puckerBloat(amount: 0.3),
                     .roughen(size: 3, detail: 10, smooth: true, seed: 4), .roundCorners(radius: 9)] {
            let source = shape(.rectangle(box), stack(kind))
            let a = fine.resolved(source.transformed(t)).contours
            let b = fine.resolved(source).transformed(t).contours
            #expect(a.count == b.count)
            for path in a { #expect(deviation(path, from: b) < 0.1, "\(kind)") }
        }
    }

    @Test func randomEffectsRepeat() {
        for kind in [Effect.Kind.roughen(size: 5, detail: 12, smooth: false, seed: 9), .tweak(amount: Vec2(4, 4), seed: 9)] {
            var other = geometry
            other.effectCache = EffectCache()
            let source = shape(.rectangle(box), stack(kind))
            #expect(geometry.resolved(source) == other.resolved(source))
        }
        let one = shape(.rectangle(box), stack(.roughen(size: 5, detail: 12, smooth: false, seed: 1)))
        let two = shape(.rectangle(box), stack(.roughen(size: 5, detail: 12, smooth: false, seed: 2)))
        #expect(geometry.resolved(one).contours != geometry.resolved(two).contours)
    }

    @Test func restingMeshIsTheIdentityAndReproducesLines() {
        for (columns, rows) in [(1, 1), (2, 3), (8, 8)] {
            let mesh = Envelope(columns: columns, rows: rows)
            #expect(mesh.isIdentity)
            for p in [Vec2(0, 0), Vec2(0.31, 0.77), Vec2(1, 1), Vec2(-0.2, 1.3)] {
                #expect(mesh.map(p).approximatelyEquals(p, tolerance: 1e-9))
            }
        }
    }

    @Test func meshPassesThroughItsPoints() {
        var mesh = Envelope(columns: 3, rows: 2)
        mesh.points[5] = Vec2(0.5, 0.2)
        for i in mesh.points.indices {
            #expect(mesh.map(mesh.restPoint(i)).approximatelyEquals(mesh.points[i], tolerance: 1e-9))
        }
    }

    @Test func freeDistortKeepsSidesStraight() {
        var mesh = Envelope(columns: 1, rows: 1)
        mesh.points[1] = Vec2(1.4, -0.3)
        let result = geometry.resolved(shape(.rectangle(box), stack(.envelope(mesh)))).contours[0]
        #expect(result.nodes.count == 4)
        #expect(result.segments.allSatisfy { $0.isLine })
    }

    @Test func presetBecomesAnEditableMesh() {
        let warp = Warp(.arc, bend: 0.5)
        let mesh = Envelope(warp, size: box.size, columns: 4, rows: 4)
        let a = geometry.resolved(shape(.oval(in: box), stack(.warp(warp)))).contours
        let b = geometry.resolved(shape(.oval(in: box), stack(.envelope(mesh)))).contours
        #expect(deviation(b[0], from: a) < 2)
    }

    @Test func meshWavesCannotHideBetweenSamples() {
        var mesh = Envelope(columns: 8, rows: 1)
        for c in stride(from: 1, to: 8, by: 2) { mesh.points[c].y = -0.3 }
        let line = PathData(points: [Vec2(box.minX, box.minY), Vec2(box.maxX, box.minY)])
        var resampler = PathResampler(tolerance: 0.25)
        let bent = resampler.deform(line, by: EnvelopeField(mesh, box: box))
        #expect((bent.bounds?.height ?? 0) > box.height * 0.25)
    }

    @Test func roundedCornersAreCircular() {
        let result = geometry.resolved(shape(.rectangle(box), stack(.roundCorners(radius: 10)))).contours[0]
        #expect(result.nodes.count == 8)
        let center = Vec2(box.minX + 10, box.minY + 10)
        let corner = result.segments.flatMap { s in (0...6).map { s.point(at: Double($0) / 6) } }
            .filter { $0.x < center.x && $0.y < center.y }
        #expect(!corner.isEmpty)
        for p in corner { #expect(abs(p.distance(to: center) - 10) < 0.02) }
        // A radius larger than the shape stops at half its shorter side.
        let pill = geometry.resolved(shape(.rectangle(box), stack(.roundCorners(radius: 500)))).contours[0]
        #expect(pill.isFinite)
        #expect(pill.nodes.count == 6)
    }

    @Test func zigzagAndPuckerMoveTheRightWay() {
        let zigzag = geometry.resolved(shape(.rectangle(box), stack(.zigzag(amplitude: 5, ridges: 3, smooth: false))))
        #expect(zigzag.contours[0].nodes.count == 16)
        let bloated = geometry.resolved(shape(.rectangle(box), stack(.puckerBloat(amount: 0.3)))).contours[0]
        #expect(bloated.nodes[0].anchor.distance(to: box.center) < box.corners[0].distance(to: box.center))
        #expect((bloated.bounds?.height ?? 0) > box.height)
    }

    @Test func groupsShareOneCage() {
        let left = shape(.rectangle(Rect(x: 0, y: 0, width: 50, height: 50)))
        let right = shape(.rectangle(Rect(x: 150, y: 0, width: 50, height: 50)))
        let group = Element(id: ElementID(9), content: .group([left, right]), effects: stack(.warp(Warp(.rise, bend: 1))))
        let children = geometry.resolved(group).children ?? []
        #expect(children.count == 2)
        // The left half goes down and the right half up.
        #expect((children[0].contours[0].bounds?.midY ?? 0) > 25)
        #expect((children[1].contours[0].bounds?.midY ?? 0) < 25)
    }

    @Test func copiesCarryTheirSourcesEffect() {
        let source = shape(.rectangle(box), stack(.warp(Warp(.arch, bend: 0.5))))
        let grid = Replicator(.grid(columns: 3, rows: 1, step: Vec2(300, 0), stagger: 0))
        let replica = Element(id: ElementID(2), content: .replica(grid, [source]))
        let copies = geometry.copies(of: replica)
        #expect(copies.count == 3)
        #expect(copies.allSatisfy { $0.effects == nil && $0.contours[0].nodes.count >= 4 })
        #expect((geometry.bounds(of: replica)?.height ?? 0) > box.height)
        var bentWhole = Element(id: ElementID(2), content: .replica(grid, [shape(.rectangle(box))]))
        bentWhole.effects = stack(.warp(Warp(.arc, bend: 0.5)))
        #expect(geometry.resolved(bentWhole).children?.count == 3)
    }

    @Test func textStaysText() {
        let text = Element(id: ElementID(3), content: .text(TextBox(text: "Hello", width: 200), Style(fill: .color(.black))),
                           effects: stack(.warp(Warp(.flag, bend: 0.8))))
        #expect(text.text == "Hello")
        #expect(geometry.resolved(text).contours.count == 5)
        var off = text
        off.effects?.effects[0].enabled = false
        #expect(geometry.resolved(off).text == "Hello")
    }

    @Test func picturesAreCutUpOnlyWhenTheyBend() throws {
        let id = ImageID(hashing: Data([1]))
        var g = geometry
        g.images[id] = ImageAsset(data: Data([1]), pixelSize: Size2(100, 60), mimeType: "image/png")
        var picture = Element(id: ElementID(4), content: .image(id, .identity), effects: stack(.warp(Warp(.arc, bend: 0.6))))
        #expect((g.resolved(picture).children?.count ?? 0) > 8)
        #expect((g.bounds(of: picture)?.height ?? 0) > 60)
        picture.effects = nil
        #expect(g.resolved(picture) == picture)
    }

    @Test func aStraightLineCanBeBent() {
        let line = shape(PathData(points: [Vec2(0, 0), Vec2(100, 0)]), stack(.warp(Warp(.arch, bend: 1))))
        #expect((geometry.bounds(of: line)?.height ?? 0) > 10)
    }

    @Test func runawayOutlinesAreCapped() {
        let glyphs = (0..<400).map { PathData.oval(in: Rect(x: Double($0), y: 0, width: 200, height: 200)) }
        let element = Element(id: ElementID(5), content: .compoundPath(glyphs, Style(fill: .color(.black))),
                              effects: stack(.warp(Warp(.twist, bend: 1))))
        var fine = geometry
        fine.tolerance = 1e-7
        let count = fine.resolved(element).contours.reduce(0) { $0 + $1.nodes.count }
        #expect(count <= EffectResolver.nodeLimit)
    }

    @Test func deepGroupsFitOnASmallThread() async {
        var nested = shape(.rectangle(box))
        for i in 0..<120 { nested = Element(id: ElementID(UInt64(i + 10)), content: .group([nested])) }
        nested.effects = stack(.warp(Warp(.arc, bend: 0.5)), .roundCorners(radius: 4))
        let source = nested
        let height = await withCheckedContinuation { done in
            // Tiles are drawn on threads with half a megabyte of stack.
            let thread = Thread { done.resume(returning: geometry.bounds(of: source)?.height ?? 0) }
            thread.stackSize = 512 * 1024
            thread.start()
        }
        #expect(height > box.height / 2)
    }

    @Test func toleranceGoesInSteps() {
        #expect(ElementGeometry.tolerance(forScale: 1) == 0.25)
        #expect(ElementGeometry.tolerance(forScale: 2) == 0.0625)
        #expect(ElementGeometry.tolerance(forScale: 4) == 0.0625)
        #expect(ElementGeometry.tolerance(forScale: 1, coarse: true) == 1)
    }
}

@Suite(.enabled(if: ProcessInfo.processInfo.environment["LIBREPATH_PERF"] != nil)) struct EffectPerformance {
    @Test func tenThousandSegmentsThroughArc() {
        let paths = (0..<2500).map { i in
            PathData.oval(in: Rect(x: Double(i % 50) * 20, y: Double(i / 50) * 20, width: 16, height: 16))
        }
        let area = Rect(x: 0, y: 0, width: 1000, height: 1000)
        let field = FusedField(fields: [WarpField(Warp(.arc, bend: 0.5), box: area)], frame: .identity, inverse: .identity)
        var count = 0
        let time = ContinuousClock().measure {
            var resampler = PathResampler(tolerance: 1)
            for path in paths { count += resampler.deform(path, by: field).nodes.count }
        }
        print("PERF arc 10k segments: \(time), \(count) nodes")
    }
}
