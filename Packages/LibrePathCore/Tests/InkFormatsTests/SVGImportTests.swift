import Foundation
import InkFormats
import InkGeometry
import InkModel
import Testing

private func bounds(_ element: Element) -> Rect? {
    ElementGeometry(images: [:], textEngine: MonoTextEngine()).bounds(of: element)
}

private func box(_ element: Element?) -> TextBox? {
    if case .text(let box, _) = element?.content { box } else { nil }
}

@Suite struct SVGImportTests {
    @Test func basicShapes() throws {
        let all = try elements("""
            <rect x="10" y="20" width="30" height="40"/>
            <rect x="0" y="0" width="100" height="60" rx="10" ry="20"/>
            <circle cx="50" cy="60" r="10"/>
            <ellipse cx="50" cy="60" rx="20" ry="10"/>
            <line x1="1" y1="2" x2="3" y2="4"/>
            <polyline points="0,0 10,0 10,10"/>
            <polygon points="0,0 10,0 10,10 0,0"/>
            <rect width="0" height="10"/><circle r="0"/><polyline points="1"/><path/>
            """)
        try #require(all.count == 7)
        expectClose(bounds(all[0]), Rect(x: 10, y: 20, width: 30, height: 40))
        #expect(all[0].path?.nodes.count == 4)
        expectClose(bounds(all[1]), Rect(x: 0, y: 0, width: 100, height: 60))
        // Elliptical corners: the top edge starts 10 in and the left edge 20 down.
        let anchors = try #require(all[1].path).nodes.map(\.anchor)
        #expect(anchors.contains { $0.distance(to: Vec2(10, 0)) < 1e-6 })
        #expect(anchors.contains { $0.distance(to: Vec2(0, 20)) < 1e-6 })
        expectClose(bounds(all[2]), Rect(x: 40, y: 50, width: 20, height: 20))
        #expect(all[2].path?.nodes.count == 4)
        expectClose(bounds(all[3]), Rect(x: 30, y: 50, width: 40, height: 20))
        #expect(all[4].path?.nodes.map(\.anchor) == [Vec2(1, 2), Vec2(3, 4)])
        #expect(all[5].path?.closed == false)
        #expect(all[6].path?.closed == true)
        #expect(all[6].path?.nodes.count == 3)
    }

    @Test func rotatedCircleStaysACircle() throws {
        let all = try elements(#"<g transform="rotate(45)"><circle cx="100" cy="0" r="10"/></g>"#)
        let c = 100 / 2.0.squareRoot()
        expectClose(bounds(all[0]), Rect(x: c - 10, y: c - 10, width: 20, height: 20), 0.01)
    }

    @Test func multipleContoursMakeACompoundPath() throws {
        let all = try elements(#"<path d="M0 0H10V10Z M2 2H4V4Z" fill-rule="evenodd"/>"#)
        #expect(all.first?.contours.count == 2)
        #expect(all.first?.path == nil)
        #expect(all.first?.style?.fillRule == .evenOdd)
    }

    @Test func styleCascade() throws {
        let all = try elements("""
            <g fill="red" stroke="blue" stroke-width="4">
              <path d="M0 0H1"/>
              <path d="M0 0H1" fill="lime" style="fill: #000080; stroke-width:2; stroke-linejoin: round"/>
              <g transform="scale(3)"><path d="M0 0H1" stroke-dasharray="2 1" stroke-linecap="square"/></g>
            </g>
            <path d="M0 0H1"/>
            """)
        try #require(all.count == 2)
        let group = try #require(all[0].children)
        #expect(group[0].style?.fill == .color(rgb(255, 0, 0)))
        #expect(group[0].style?.stroke == LineStyle(width: 4, join: .miter, color: rgb(0, 0, 255)))
        // The style attribute wins over presentation attributes.
        #expect(group[1].style?.fill == .color(rgb(0, 0, 128)))
        #expect(group[1].style?.stroke?.width == 2)
        #expect(group[1].style?.stroke?.join == .round)
        // Widths and dashes follow the transform into document space.
        #expect(group[2].style?.stroke?.width == 12)
        #expect(group[2].style?.stroke?.dash == [6, 3])
        #expect(group[2].style?.stroke?.cap == .square)
        #expect(all[1].style?.fill == .color(.black))
        #expect(all[1].style?.stroke == nil)
    }

    @Test func opacityAndPaintAlpha() throws {
        let all = try elements("""
            <path d="M0 0H1" fill="currentColor" color="#ff0000" fill-opacity="0.5" opacity="50%" \
            stroke="rgba(0,0,0,0.5)" stroke-opacity="0.5"/>
            """)
        #expect(all[0].opacity == 0.5)
        #expect(all[0].style?.fill == .color(rgb(255, 0, 0, 0.5)))
        #expect(all[0].style?.stroke?.color.alpha == 0.25)
    }

    @Test func hiddenElementsAreKeptTransparent() throws {
        let all = try elements("""
            <path d="M0 0H1" display="none"/>
            <path d="M0 0H1" visibility="hidden"/>
            <g visibility="hidden"><path d="M0 0H1" visibility="visible"/><path d="M0 0H1"/></g>
            """)
        #expect(all.map(\.opacity) == [0, 0, 1])
        #expect(all[2].children?.map(\.opacity) == [1, 0])
    }

    @Test(arguments: [
        ("", Rect(x: 50, y: 0, width: 100, height: 100)),
        ("xMinYMid meet", Rect(x: 0, y: 0, width: 100, height: 100)),
        ("xMaxYMax", Rect(x: 100, y: 0, width: 100, height: 100)),
        ("none", Rect(x: 0, y: 0, width: 200, height: 100)),
        ("xMidYMin slice", Rect(x: 0, y: 0, width: 200, height: 200)),
        ("xMidYMax slice", Rect(x: 0, y: -100, width: 200, height: 200)),
    ])
    func preserveAspectRatio(value: String, expected: Rect) throws {
        let all = try elements(#"<rect width="10" height="10"/>"#,
                               attributes: #"width="200" height="100" viewBox="0 0 10 10" preserveAspectRatio="\#(value)""#)
        expectClose(bounds(all[0]), expected)
    }

    @Test func viewBoxOriginAndUnits() throws {
        let result = try importSVG(#"<rect x="10" y="20" width="10" height="10"/>"#,
                                   attributes: #"width="1in" height="100px" viewBox="10 20 72 80""#)
        #expect(result.drawing.size == Size2(72, 80))
        expectClose(bounds(result.drawing.allElements[0]), Rect(x: 0, y: 0, width: 10, height: 10))
    }

    @Test func sizeComesFromContentWhenMissing() throws {
        let result = try importSVG(#"<rect x="10" y="20" width="200" height="100"/>"#, attributes: "")
        #expect(result.drawing.size == Size2(210, 120))
        let tiny = try importSVG("", attributes: #"width="2" height="1000000""#)
        #expect(tiny.drawing.size == Size2(Drawing.minimumDimension, Drawing.maximumDimension))
        #expect(tiny.drawing.layers.count == 1)
    }

    @Test func useAndSymbols() throws {
        let all = try elements("""
            <defs><rect id="r" width="10" height="10"/></defs>
            <symbol id="s" viewBox="0 0 2 2"><rect width="1" height="1"/></symbol>
            <use xlink:href="#r" x="5" y="6" fill="#00ff00"/>
            <use href="#r" transform="scale(2)" opacity="0.5"/>
            <use xlink:href="#s" x="100" y="100" width="40" height="40"/>
            <use xlink:href="#missing"/>
            """)
        try #require(all.count == 3)
        expectClose(bounds(all[0]), Rect(x: 5, y: 6, width: 10, height: 10))
        #expect(all[0].style?.fill == .color(rgb(0, 255, 0)))
        expectClose(bounds(all[1]), Rect(x: 0, y: 0, width: 20, height: 20))
        #expect(all[1].opacity == 0.5)
        expectClose(bounds(all[2]), Rect(x: 100, y: 100, width: 20, height: 20))
    }

    @Test func layersAndGroups() throws {
        let drawing = try importSVG("""
            <path d="M0 0H1"/>
            <g id="art" opacity="0.5">
              <g opacity="0.5"><path d="M0 0H1" opacity="0.5"/></g>
              <g><path d="M0 0H1"/><path d="M0 0H2"/></g>
              <g/>
            </g>
            <g id="empty"/>
            <path d="M0 0H1"/>
            """).drawing
        #expect(drawing.layers.map(\.name) == ["Untitled", "art", "Untitled"])
        #expect(drawing.layers[1].opacity == 0.5)
        let art = drawing.layers[1].elements
        try #require(art.count == 2)
        // A group of one is unwrapped, keeping its opacity.
        #expect(art[0].path != nil)
        #expect(art[0].opacity == 0.25)
        #expect(art[1].children?.count == 2)
        #expect(Set(drawing.layers.map(\.id)).count == 3)
    }

    @Test func gradientsRelativeToTheObject() throws {
        let all = try elements("""
            <linearGradient id="base"><stop offset="0" stop-color="red"/>\
            <stop offset="100%" style="stop-color: blue; stop-opacity: 0.5"/></linearGradient>
            <rect x="10" y="20" width="100" height="50" fill="url(#down)"/>
            <rect x="10" y="20" width="100" height="50" fill="url(#base)" transform="translate(5 5)"/>
            <linearGradient id="down" x2="0" y2="1" xlink:href="#base"/>
            """)
        let down = try #require(all[0].style)
        // Forward reference, with stops inherited.
        #expect(down.fill?.gradient?.stops == [
            GradientStop(color: rgb(255, 0, 0), ratio: 0), GradientStop(color: rgb(0, 0, 255, 0.5), ratio: 1),
        ])
        expectClose(try #require(down.fillTransform).transformedStart, Vec2(10, 20))
        expectClose(try #require(down.fillTransform).transformedEnd, Vec2(10, 70))
        let across = try #require(all[1].style?.fillTransform)
        expectClose(across.transformedStart, Vec2(15, 25))
        expectClose(across.transformedEnd, Vec2(115, 25))
    }

    @Test func gradientsInUserSpace() throws {
        let all = try elements("""
            <defs><radialGradient id="g" gradientUnits="userSpaceOnUse" cx="50%" cy="100" r="40" \
            gradientTransform="translate(1 2)"><stop stop-color="#000"/></radialGradient>
            <linearGradient id="none" gradientUnits="userSpaceOnUse"/></defs>
            <path d="M0 0H10V10Z" fill="url(#g)"/>
            <path d="M0 0H10V10Z" fill="url(#none)"/>
            <path d="M0 0H10V10Z" fill="url(#missing) red"/>
            """)
        let style = try #require(all[0].style)
        #expect(style.fill?.gradient?.kind == .radial)
        expectClose(try #require(style.fillTransform).transformedStart, Vec2(201, 102))
        expectClose(try #require(style.fillTransform).transformedEnd, Vec2(241, 102))
        // No stops paints nothing; a missing gradient uses its fallback.
        #expect(all[1].style?.fill == nil)
        #expect(all[2].style?.fill == .color(rgb(255, 0, 0)))
    }

    @Test func clipPathsBecomeMasks() throws {
        let all = try elements("""
            <clipPath id="c"><circle cx="50" cy="50" r="20"/></clipPath>
            <clipPath id="two" clipPathUnits="objectBoundingBox">
              <rect width="0.5" height="0.5" clip-rule="evenodd"/><rect x="0.5" y="0.5" width="0.5" height="0.5"/>
            </clipPath>
            <rect width="100" height="100" fill="red" clip-path="url(#c)"/>
            <g clip-path="url(#two)"><rect x="10" y="10" width="20" height="20"/><path d="M10 10h5"/></g>
            """)
        try #require(all.count == 2)
        let mask = try #require(all[0].style)
        expectClose(bounds(all[0]), Rect(x: 30, y: 30, width: 40, height: 40))
        #expect(mask.fill == nil)
        #expect(mask.stroke == nil)
        #expect(mask.masked?.count == 1)
        #expect(mask.masked?.first?.style?.fill == .color(rgb(255, 0, 0)))
        #expect(all[1].contours.count == 2)
        expectClose(Rect.union(all[1].contours.map(\.bounds)), Rect(x: 10, y: 10, width: 20, height: 20))
        #expect(all[1].style?.fillRule == .evenOdd)
        #expect(all[1].style?.masked?.count == 2)
    }

    @Test func images() throws {
        let href = "data:image/png;base64,\n" + SampleImage.png.base64EncodedString()
        let result = try importSVG("""
            <image x="10" y="10" width="20" height="30" xlink:href="\(href)"/>
            <image width="40" height="30" xlink:href="\(href)"/>
            <image width="40" height="30" xlink:href="\(href)" preserveAspectRatio="none"/>
            <image width="5" height="5" xlink:href="photo.png"/>
            """)
        let drawing = result.drawing
        #expect(drawing.images.count == 1)
        #expect(drawing.images.values.first?.pixelSize == Size2(2, 3))
        #expect(result.warnings.count == 1)
        let geometry = ElementGeometry(drawing: drawing, textEngine: MonoTextEngine())
        let all = drawing.allElements
        try #require(all.count == 3)
        expectClose(geometry.bounds(of: all[0]), Rect(x: 10, y: 10, width: 20, height: 30))
        expectClose(geometry.bounds(of: all[1]), Rect(x: 10, y: 0, width: 20, height: 30))
        expectClose(geometry.bounds(of: all[2]), Rect(x: 0, y: 0, width: 40, height: 30))
    }

    @Test func textIsPlacedByItsBaseline() throws {
        let all = try elements("""
            <text x="10" y="50" font-size="20" font-family="'Courier New', monospace" fill="red">  Hello
               world </text>
            """)
        let text = try #require(box(all.first))
        #expect(text.text == "Hello world")
        #expect(text.fontName == "Courier New")
        #expect(text.fontSize == 20)
        // The baseline of this engine is 16 below the top of the box.
        expectClose(text.transform.apply(.zero), Vec2(10, 34))
        #expect(text.width >= 110)
        #expect(all[0].style?.fill == .color(rgb(255, 0, 0)))
    }

    @Test func textAnchors() throws {
        let all = try elements("""
            <text x="200" y="50" font-size="20" text-anchor="middle">abcd</text>
            <text x="200" y="50" font-size="20" text-anchor="end">abcd</text>
            """)
        let middle = try #require(box(all[0]))
        #expect(middle.alignment == .center)
        #expect(abs(middle.transform.apply(Vec2(middle.width / 2, 0)).x - 200) < 1e-6)
        let end = try #require(box(all[1]))
        #expect(end.alignment == .right)
        #expect(abs(end.transform.apply(Vec2(end.width, 0)).x - 200) < 1e-6)
    }

    @Test func spansAndReferences() throws {
        let all = try elements("""
            <defs><text id="shared">shared words</text></defs>
            <text font-size="20"><tspan x="0" y="20">one</tspan><tspan x="0" y="44">two</tspan></text>
            <text x="100" y="100" font-size="20">ab<tspan fill="red">cd</tspan><tref xlink:href="#shared"/></text>
            <text x="0 30" y="200" font-size="20">xyz</text>
            """)
        try #require(all.count == 3)
        let lines = try #require(all[0].children)
        #expect(lines.map { box($0)?.text } == ["one", "two"])
        #expect(box(lines[1])?.transform.apply(.zero) == Vec2(0, 28))
        // Spans continue where the previous one stopped.
        let parts = try #require(all[1].children)
        #expect(parts.map { box($0)?.text } == ["ab", "cd", "shared words"])
        #expect(box(parts[1])?.transform.apply(.zero).x == 120)
        #expect(box(parts[2])?.transform.apply(.zero).x == 140)
        #expect(parts[1].style?.fill == .color(rgb(255, 0, 0)))
        // A list of positions splits the characters it covers.
        #expect(all[2].children?.map { box($0)?.text } == ["x", "yz"])
    }

    @Test func textOnAPath() throws {
        let all = try elements("""
            <defs><path id="p" d="M0 0H200" transform="translate(0 100)"/></defs>
            <text font-size="20" transform="translate(10 0)">
              <textPath xlink:href="#p" startOffset="50%" text-anchor="middle">along <tspan>it</tspan></textPath>
            </text>
            """)
        guard case .textOnPath(let path, let run, _) = try #require(all.first).content else {
            Issue.record("not text on a path")
            return
        }
        #expect(run.text == "along it")
        expectClose(path.nodes[0].anchor, Vec2(10, 100))
        expectClose(path.nodes[1].anchor, Vec2(210, 100))
        // Centred on the middle: eight characters of 10 points.
        #expect(abs(run.startOffset - 60) < 1e-6)
        #expect(run.transform == .translation(10, 0))
    }

    @Test func settingsAndThumbnail() throws {
        let result = try importSVG("""
            <metadata><inkpad:thumbnail xlink:href="data:image/jpeg;base64,
            \(SampleImage.jpeg.base64EncodedString())"/></metadata>
            <metadata><inkpad:setting key="Units" value="Inches"/><inkpad:setting key="GridSpacing" value="18"/>
            <inkpad:setting key="ShowGrid" value="1"/><inkpad:setting key="SnapToGrid" value="0"/>
            <inkpad:setting key="Unknown" value="x"/></metadata>
            """)
        #expect(result.thumbnail == SampleImage.jpeg)
        #expect(result.drawing.settings == DrawingSettings(units: .inches, showGrid: true, gridSpacing: 18))
    }

    @Test func legacyMaskKeepsItsPaint() throws {
        let drawing = try Goldens.load("mask").result.drawing
        let style = try #require(drawing.allElements.first?.style)
        #expect(style.fill == .color(rgb(0xf2, 0xf2, 0xcc)))
        #expect(style.stroke?.color == .black)
        #expect(style.stroke?.width == 6)
        #expect(style.masked?.count == 8)
        #expect(style.masked?.allSatisfy { $0.style?.fill == .color(rgb(0xcc, 0x33, 0x80)) } == true)
    }

    @Test func legacyTextAndTextPath() throws {
        let texts = try Goldens.load("text").result.drawing.allElements
        #expect(texts.compactMap { box($0)?.alignment } == [.left, .center, .right, .left])
        let first = try #require(box(texts.first))
        #expect(first.text == "Sphinx of black quartz, judge my vow. Inkpad.")
        #expect(first.fontName == "Helvetica")
        #expect(first.fontSize == 28)
        #expect(first.width == 300)
        #expect(first.transform == .translation(50, 30))
        let last = try #require(texts.last?.style)
        // The gradient was written in the text's coordinates.
        expectClose(try #require(last.fillTransform).transformedStart, Vec2(20, 355), 0.01)
        expectClose(try #require(last.fillTransform).transformedEnd, Vec2(320, 355), 0.01)

        let along = try Goldens.load("textpath").result.drawing.allElements
        guard case .textOnPath(_, let run, _) = try #require(along.first).content else {
            Issue.record("not text on a path")
            return
        }
        #expect(run.text == "Text flowing around an oval path in Inkpad")
        #expect(run.startOffset == 20)
        #expect(run.fontSize == 32)
    }

    @Test func legacyEffects() throws {
        let blends = try Goldens.load("blendmodes").result.drawing.allElements.map(\.blendMode)
        #expect(Set(blends) == [.normal, .multiply, .screen, .overlay, .darken, .lighten, .difference, .exclusion,
                               .hue, .saturation, .color, .luminosity])
        let shadows = try Goldens.load("shadows").result.drawing.allElements.compactMap(\.shadow)
        #expect(shadows.map(\.radius) == [8, 0, 12])
        #expect(shadows.map(\.offset) == [14, 20, 10])
        #expect(shadows[0].color == rgb(0, 0, 0, 0.6))
        let dashes = try Goldens.load("dashes").result.drawing.allElements.compactMap { $0.style?.stroke?.dash }
        #expect(dashes == [[8, 4], [20, 8, 4, 8], [1, 6], [12, 6]])
    }
}
