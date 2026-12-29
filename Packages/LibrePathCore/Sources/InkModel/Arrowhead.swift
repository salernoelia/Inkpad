import Foundation
import InkGeometry

/// The built-in arrowheads. Raw values are the names legacy documents store.
public enum ArrowheadKind: String, Hashable, Sendable, Codable, CaseIterable {
    case arrow1
    case arrow2
    case arrow3
    case openCircle = "open circle"
    case closedCircle = "closed circle"
    case openSquare = "open square"
    case closedSquare = "closed square"
    case tShape = "T shape"
    case openDiamond = "open diamond"
    case closedDiamond = "closed diamond"

    public var geometry: Arrowhead { Arrowhead.all[self]! }
}

/// Outline of an arrowhead in units of the stroke width, pointing along +x.
public struct Arrowhead: Sendable {
    /// Filled with the non-zero rule.
    public let outline: [PathData]
    /// Point placed on the shortened end of the stroke.
    let attachment: Vec2
    let capAdjustment: Vec2
    public let bounds: Rect

    private init(_ outline: [PathData], attachment: Vec2, capAdjustment: Vec2 = .zero) {
        // Shift so that the bounding box starts at the origin.
        let box = Rect.union(outline.map(\.bounds))!
        let shift = Transform.translation(-box.minX, -box.minY)
        self.outline = outline.map { $0.transformed(shift) }
        self.attachment = attachment - box.origin
        self.capAdjustment = capAdjustment
        self.bounds = Rect(x: 0, y: 0, width: box.width, height: box.height)
    }

    public func attachmentPoint(buttCap: Bool) -> Vec2 {
        buttCap ? attachment + capAdjustment : attachment
    }

    /// How far the stroke is shortened, in stroke widths.
    public func insetLength(buttCap: Bool) -> Double {
        bounds.width - attachmentPoint(buttCap: buttCap).x
    }

    public func placement(at point: Vec2, strokeWidth: Double, angle: Double, buttCap: Bool) -> Transform {
        let attach = attachmentPoint(buttCap: buttCap)
        return Transform.translation(-attach.x, -attach.y)
            .concatenating(.rotation(angle))
            .concatenating(.scale(strokeWidth, strokeWidth))
            .concatenating(.translation(point))
    }

    private static let dimension = 7.0

    static let all: [ArrowheadKind: Arrowhead] = {
        let d = dimension
        let h = d / 2
        let square = Rect(x: 0, y: 0, width: d, height: d)
        let diamondTransform = Transform.translation(-h, -h)
            .concatenating(.scale(1, -1))
            .concatenating(.rotation(Double.pi / 4))
            .concatenating(.translation(h, h))
        // Holes wind the opposite way so that non-zero filling leaves them empty.
        func ring(_ outer: PathData, _ inner: PathData) -> [PathData] { [outer.reversed(), inner] }

        var result: [ArrowheadKind: Arrowhead] = [:]
        result[.arrow1] = Arrowhead([PathData(points: [Vec2(3.0 / 8 * d, h), Vec2(0, d), Vec2(d, h), Vec2(0, 0)], closed: true)],
                                    attachment: Vec2(h, h))
        result[.arrow2] = Arrowhead([PathData(points: [Vec2(0, d), Vec2(d - 1, h), Vec2(0, 0)], closed: true)],
                                    attachment: Vec2(1.5, h))
        result[.arrow3] = Arrowhead([chevron(from: Vec2(d / 3 + 0.5, d - 0.5), tip: Vec2(d - 0.5, h),
                                             to: Vec2(d / 3 + 0.5, 0.5), width: 1)],
                                    attachment: Vec2(d - 1, h))
        result[.openCircle] = Arrowhead(ring(.oval(in: square), .oval(in: square.insetBy(1, 1))),
                                        attachment: Vec2(0.25, h), capAdjustment: Vec2(0.25, 0))
        result[.closedCircle] = Arrowhead([.oval(in: square)], attachment: Vec2(0.5, h))
        result[.openSquare] = Arrowhead(ring(.rectangle(square.insetBy(0.5, 0.5)), .rectangle(square.insetBy(1.5, 1.5))),
                                        attachment: Vec2(0.75, h), capAdjustment: Vec2(0.25, 0))
        result[.closedSquare] = Arrowhead([.rectangle(square.insetBy(0.5, 0.5))], attachment: Vec2(1, h))
        result[.tShape] = Arrowhead([.rectangle(Rect(x: 0, y: 0.5, width: 1, height: d - 1))],
                                    attachment: Vec2(0.25, h), capAdjustment: Vec2(0.25, 0))
        result[.openDiamond] = Arrowhead(
            ring(PathData.rectangle(square.insetBy(1, 1)).transformed(diamondTransform),
                 PathData.rectangle(square.insetBy(2, 2)).transformed(diamondTransform)),
            attachment: diamondTransform.apply(Vec2(1.5, 1.5)), capAdjustment: Vec2(0.25, 0))
        result[.closedDiamond] = Arrowhead([PathData.rectangle(square.insetBy(1, 1)).transformed(diamondTransform)],
                                           attachment: Vec2(1, h))
        return result
    }()

    /// Outline of a two-segment polyline with round caps and a mitred tip.
    private static func chevron(from a: Vec2, tip b: Vec2, to c: Vec2, width: Double) -> PathData {
        let r = width / 2
        let d1 = (b - a).normalized
        let d2 = (c - b).normalized
        // Normal pointing to the outside of the bend.
        func outward(_ d: Vec2) -> Vec2 {
            let n = Vec2(-d.y, d.x)
            return n.dot(Vec2(1, 0)) >= 0 ? n : -n
        }
        let n1 = outward(d1)
        let n2 = outward(d2)
        let bisector = (n1 + n2).normalized
        let cosine = max(0.1, bisector.dot(n1))
        let outerTip = b + bisector * (r / cosine)
        let innerTip = b - bisector * (r / cosine)

        /// Semicircle from `center + n·r` to `center - n·r`, bulging towards `out`.
        func cap(_ center: Vec2, _ n: Vec2, _ out: Vec2) -> [BezierNode] {
            let k = PathData.circleFactor * r
            let start = center + n * r
            let mid = center + out * r
            let end = center - n * r
            return [
                BezierNode(inPoint: start, anchor: start, outPoint: start + out * k),
                BezierNode(inPoint: mid + n * k, anchor: mid, outPoint: mid - n * k),
                BezierNode(inPoint: end + out * k, anchor: end, outPoint: end),
            ]
        }

        var nodes = [BezierNode(a + n1 * r), BezierNode(outerTip)]
        nodes += cap(c, n2, d2)
        nodes.append(BezierNode(innerTip))
        nodes += cap(a, -n1, -d1)
        nodes.removeLast()
        return PathData(nodes: nodes, closed: true)
    }
}

/// A stroke shortened to make room for arrowheads, plus their placements.
public struct ArrowedStroke: Sendable {
    public var path: PathData
    /// Arrowhead outlines in document space.
    public var arrows: [PathData]
}

extension PathData {
    /// Computes the stroke outline and arrowheads. If either requested arrow does
    /// not fit on the path, neither is drawn and the full path is stroked.
    public func arrowedStroke(_ style: LineStyle) -> ArrowedStroke {
        guard style.hasArrow, nodes.count > 1 else { return ArrowedStroke(path: self, arrows: []) }

        var working = nodes
        if closed { working.append(nodes[0]) }
        let butt = style.cap == .butt
        var arrows: [PathData] = []

        func inset(_ nodes: [BezierNode], _ head: Arrowhead) -> (nodes: [BezierNode], arrows: [PathData])? {
            guard nodes.count > 1 else { return nil }
            let tip = nodes[0].anchor
            let distance = head.insetLength(buttCap: butt) * style.width
            for i in 0..<(nodes.count - 1) {
                let a = nodes[i], b = nodes[i + 1]
                let segment = BezierSegment(p0: a.anchor, c1: a.outPoint, c2: b.inPoint, p1: b.anchor)
                guard let hit = segment.firstPoint(distantFrom: tip, by: distance) else { continue }
                let right = segment.split(at: hit.t).1
                var result = [BezierNode(inPoint: right.p0, anchor: right.p0, outPoint: right.c1),
                              BezierNode(inPoint: right.c2, anchor: b.anchor, outPoint: b.outPoint)]
                result.append(contentsOf: nodes[(i + 2)...])
                let angle = (tip - right.p0).angle
                let placement = head.placement(at: right.p0, strokeWidth: style.width, angle: angle, buttCap: butt)
                return (result, head.outline.map { $0.transformed(placement) })
            }
            return nil
        }

        if let kind = style.startArrow {
            guard let result = inset(working, kind.geometry) else { return ArrowedStroke(path: self, arrows: []) }
            working = result.nodes
            arrows += result.arrows
        }
        if let kind = style.endArrow {
            let flipped = working.reversed().map { $0.flipped() }
            guard let result = inset(flipped, kind.geometry) else { return ArrowedStroke(path: self, arrows: []) }
            working = result.nodes.reversed().map { $0.flipped() }
            arrows += result.arrows
        }
        return ArrowedStroke(path: PathData(nodes: working, closed: false), arrows: arrows)
    }
}
