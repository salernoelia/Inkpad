import CoreGraphics
import CoreText
import Foundation
import InkGeometry
import InkModel

/// Text layout through Core Text, matching the legacy app's glyph placement.
public struct CoreTextLayoutEngine: TextLayoutEngine {
    public init() {}

    /// The named font, or Helvetica when it is not installed.
    public static func font(named name: String, size: Double) -> CTFont {
        let font = CTFontCreateWithName(name as CFString, size, nil)
        if CTFontCopyPostScriptName(font) as String == name || CTFontCopyFullName(font) as String == name
            || CTFontCopyFamilyName(font) as String == name {
            return font
        }
        return CTFontCreateWithName("Helvetica" as CFString, size, nil)
    }

    private func attributedString(_ text: String, font: CTFont, alignment: TextAlign) -> CFAttributedString {
        var ctAlignment: CTTextAlignment = switch alignment {
        case .left: .left
        case .center: .center
        case .right: .right
        }
        let paragraph = withUnsafeBytes(of: &ctAlignment) { bytes in
            var setting = CTParagraphStyleSetting(spec: .alignment, valueSize: MemoryLayout<CTTextAlignment>.size,
                                                  value: bytes.baseAddress!)
            return CTParagraphStyleCreate(&setting, 1)
        }
        let attributes: [CFString: Any] = [
            kCTFontAttributeName: font,
            kCTForegroundColorFromContextAttributeName: true,
            kCTParagraphStyleAttributeName: paragraph,
        ]
        return CFAttributedStringCreate(nil, text as CFString, attributes as CFDictionary)!
    }

    public func layout(_ box: TextBox) -> TextLayout {
        let font = Self.font(named: box.fontName, size: box.fontSize)
        let string = attributedString(box.text, font: font, alignment: box.alignment)
        let framesetter = CTFramesetterCreateWithAttributedString(string)
        let width = max(box.width, 1)
        let suggested = CTFramesetterSuggestFrameSizeWithConstraints(
            framesetter, CFRange(location: 0, length: 0), nil, CGSize(width: width, height: .greatestFiniteMagnitude), nil)
        let height = max(Double(CTFontGetLeading(font)), Double(suggested.height) + 1)
        let size = Size2(width, height)

        let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: 0, length: 0),
                                             CGPath(rect: CGRect(x: 0, y: 0, width: width, height: height), transform: nil), nil)
        let lines = CTFrameGetLines(frame) as! [CTLine]
        var origins = [CGPoint](repeating: .zero, count: lines.count)
        CTFrameGetLineOrigins(frame, CFRange(location: 0, length: 0), &origins)

        var glyphs: [[PathData]] = []
        for (line, origin) in zip(lines, origins) {
            for run in CTLineGetGlyphRuns(line) as! [CTRun] {
                for glyph in shapedGlyphs(run, fallback: font) {
                    // Frame coordinates are y-up; the box is y-down.
                    let place = CGAffineTransform(translationX: origin.x + glyph.position.x,
                                                  y: height - origin.y + glyph.position.y)
                        .scaledBy(x: 1, y: -1)
                    var total = place.concatenating(box.transform.cgAffineTransform)
                    guard let path = CTFontCreatePathForGlyph(glyph.font, glyph.glyph, &total), !path.isEmpty else { continue }
                    glyphs.append(path.pathData)
                }
            }
        }
        return TextLayout(glyphs: glyphs, naturalSize: size)
    }

    private struct ShapedGlyph {
        var glyph: CGGlyph
        var position: CGPoint
        var width: Double
        var font: CTFont
    }

    private func shapedGlyphs(_ run: CTRun, fallback: CTFont) -> [ShapedGlyph] {
        let count = CTRunGetGlyphCount(run)
        guard count > 0 else { return [] }
        var buffer = [CGGlyph](repeating: 0, count: count)
        var positions = [CGPoint](repeating: .zero, count: count)
        var advances = [CGSize](repeating: .zero, count: count)
        CTRunGetGlyphs(run, CFRange(location: 0, length: 0), &buffer)
        CTRunGetPositions(run, CFRange(location: 0, length: 0), &positions)
        CTRunGetAdvances(run, CFRange(location: 0, length: 0), &advances)
        let attributes = CTRunGetAttributes(run) as NSDictionary
        // Font fallback can give each run its own font.
        let font = attributes[kCTFontAttributeName as String].map { $0 as! CTFont } ?? fallback
        return (0..<count).map {
            ShapedGlyph(glyph: buffer[$0], position: positions[$0], width: Double(advances[$0].width), font: font)
        }
    }

    // MARK: Text on a path

    private static let maxOutwardKernAdjustment = -0.25

    public func layout(_ run: TextRun, along path: PathData) -> TextLayout {
        // Lay out in the object's own space so that glyphs scale with it.
        let natural = path.transformed(run.transform.inverted() ?? .identity)
        let segments = natural.segments
        guard !run.text.isEmpty, !segments.isEmpty else { return TextLayout(glyphs: []) }
        let lengths = segments.map(\.length)
        let total = lengths.reduce(0, +)
        guard total > 0 else { return TextLayout(glyphs: []) }

        let font = Self.font(named: run.fontName, size: run.fontSize)
        let line = CTLineCreateWithAttributedString(attributedString(run.text, font: font, alignment: .left))
        guard CTLineGetGlyphCount(line) > 0 else { return TextLayout(glyphs: []) }

        let count = segments.count
        var current = 0
        var covered = 0.0  // length of the segments before `current`
        for (i, length) in lengths.enumerated() {
            if covered + length > run.startOffset {
                current = i
                break
            }
            covered += length
        }

        func cornerAtEnd(_ index: Int) -> Bool {
            if !path.closed && index >= count - 1 { return false }
            let a = segments[index % count]
            let b = segments[(index + 1) % count]
            return !Vec2.collinear(a.c2 == a.p1 ? a.c1 : a.c2, a.p1, b.c1 == b.p0 ? b.c2 : b.c1)
        }

        var glyphs: [[PathData]] = []
        var kern = 0.0
        var previousQuad: [Vec2] = []
        var overflow = false
        let limit = total + (path.closed ? run.startOffset : 0)

        shaping: for ctRun in CTLineGetGlyphRuns(line) as! [CTRun] {
            var avoidPrevious = false
            for glyph in shapedGlyphs(ctRun, fallback: font) {
                guard let base = CTFontCreatePathForGlyph(glyph.font, glyph.glyph, nil), !base.isEmpty else { continue }
                let width = glyph.width
                var attempts = 0
                while true {
                    attempts += 1
                    var start = 0.0, end = 0.0, mid = 0.0
                    while true {
                        start = run.startOffset + Double(glyph.position.x) + kern
                        end = start + width
                        mid = (start + end) / 2
                        if end > limit || current > count * 3 {
                            overflow = true
                            break shaping
                        }
                        while mid >= covered + lengths[current % count], current <= count * 3 {
                            if cornerAtEnd(current) { avoidPrevious = true }
                            covered += lengths[current % count]
                            current += 1
                        }
                        let segmentEnd = covered + lengths[current % count]
                        if end > segmentEnd, cornerAtEnd(current), segmentEnd - (run.startOffset + Double(glyph.position.x)) > kern {
                            // Push a glyph that overshoots a corner onto the next segment.
                            kern = segmentEnd - (run.startOffset + Double(glyph.position.x))
                        } else {
                            break
                        }
                    }

                    let segment = segments[current % count]
                    let t = segment.parameter(atDistance: mid - covered)
                    let point = segment.point(at: t)
                    let tangent = segment.tangent(at: t)
                    let curvature = segment.curvature(at: t)
                    if curvature > 0 {
                        avoidPrevious = true
                    } else if !avoidPrevious, attempts == 1 {
                        kern += max(curvature * 5, Self.maxOutwardKernAdjustment) * width
                    }

                    let transform = CGAffineTransform(translationX: -width / 2, y: 0)
                        .concatenating(CGAffineTransform(rotationAngle: atan2(-tangent.y, tangent.x)))
                        .concatenating(CGAffineTransform(scaleX: 1, y: -1))
                        .concatenating(CGAffineTransform(translationX: point.x, y: point.y))
                        .concatenating(run.transform.cgAffineTransform)
                    let box = base.boundingBoxOfPath.insetBy(dx: 0.01, dy: 0.01)
                    let quad = [CGPoint(x: box.minX, y: box.minY), CGPoint(x: box.maxX, y: box.minY),
                                CGPoint(x: box.maxX, y: box.maxY), CGPoint(x: box.minX, y: box.maxY)]
                        .map { Vec2($0.applying(transform)) }

                    if avoidPrevious, attempts < 64, Self.quadsIntersect(quad, previousQuad) {
                        kern += max(width / 8, 0.5)
                        continue
                    }
                    var total = transform
                    if let outline = base.copy(using: &total) { glyphs.append(outline.pathData) }
                    avoidPrevious = false
                    previousQuad = quad
                    break
                }
            }
        }
        return TextLayout(glyphs: glyphs, overflow: overflow)
    }

    /// Separating axis test for two convex quadrilaterals.
    static func quadsIntersect(_ a: [Vec2], _ b: [Vec2]) -> Bool {
        guard a.count == 4, b.count == 4 else { return false }
        for polygon in [a, b] {
            for i in 0..<4 {
                let edge = polygon[(i + 1) % 4] - polygon[i]
                let axis = Vec2(-edge.y, edge.x)
                let pa = a.map { $0.dot(axis) }
                let pb = b.map { $0.dot(axis) }
                if pa.max()! < pb.min()! || pb.max()! < pa.min()! { return false }
            }
        }
        return true
    }
}
