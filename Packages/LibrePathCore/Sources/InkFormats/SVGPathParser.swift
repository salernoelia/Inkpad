import Foundation
import InkGeometry

/// Parses the `d` attribute. As the SVG specification asks, parsing stops at the
/// first error and whatever was read up to there is kept.
public enum SVGPathParser {
    /// Coordinates beyond this are treated as errors, so that geometry maths
    /// downstream stays finite.
    static let coordinateLimit = 1e8

    /// One contour per subpath. A move that draws nothing is dropped unless
    /// `keepingEmptySubpaths` is set or there is nothing else.
    public static func parse(_ d: String, keepingEmptySubpaths: Bool = false) -> [PathData] {
        var builder = PathBuilder()
        var scanner = SVGScanner(d)
        var command: UInt8 = 0

        scanning: while true {
            scanner.skipSeparators()
            guard let next = scanner.peek else { break }
            if Self.commands.contains(next) {
                // Path data has to start with a move.
                guard command != 0 || next == UInt8(ascii: "M") || next == UInt8(ascii: "m") else { break }
                command = next
                scanner.index += 1
                if command == UInt8(ascii: "Z") || command == UInt8(ascii: "z") {
                    builder.close()
                    continue
                }
            } else {
                // Repeated arguments reuse the command; after a move they draw lines.
                switch command {
                case UInt8(ascii: "M"): command = UInt8(ascii: "L")
                case UInt8(ascii: "m"): command = UInt8(ascii: "l")
                case 0, UInt8(ascii: "Z"), UInt8(ascii: "z"): break scanning
                default: break
                }
            }

            let relative = command >= 0x61
            let origin = relative ? builder.current : .zero
            func point() -> Vec2? {
                guard let x = scanner.number(), let y = scanner.number() else { return nil }
                return valid(Vec2(x, y) + origin)
            }

            switch command | 0x20 {
            case UInt8(ascii: "m"):
                guard let p = point() else { break scanning }
                builder.move(to: p)
            case UInt8(ascii: "l"):
                guard let p = point() else { break scanning }
                builder.line(to: p)
            case UInt8(ascii: "h"):
                guard let x = scanner.number(), let p = valid(Vec2(x + origin.x, builder.current.y)) else { break scanning }
                builder.line(to: p)
            case UInt8(ascii: "v"):
                guard let y = scanner.number(), let p = valid(Vec2(builder.current.x, y + origin.y)) else { break scanning }
                builder.line(to: p)
            case UInt8(ascii: "c"):
                guard let c1 = point(), let c2 = point(), let p = point() else { break scanning }
                builder.cubic(c1, c2, p)
            case UInt8(ascii: "s"):
                let c1 = builder.reflectedCubicControl
                guard let c2 = point(), let p = point() else { break scanning }
                builder.cubic(c1, c2, p)
            case UInt8(ascii: "q"):
                guard let q = point(), let p = point() else { break scanning }
                builder.quadratic(q, p)
            case UInt8(ascii: "t"):
                let q = builder.reflectedQuadraticControl
                guard let p = point() else { break scanning }
                builder.quadratic(q, p)
            case UInt8(ascii: "a"):
                guard let rx = scanner.number(), let ry = scanner.number(), let rotation = scanner.number(),
                      let large = scanner.flag(), let sweep = scanner.flag(), let p = point() else { break scanning }
                builder.arc(rx: rx, ry: ry, rotation: rotation * Double.pi / 180, large: large, sweep: sweep, to: p)
            default:
                break scanning
            }
        }
        return builder.finish(keepingEmptySubpaths: keepingEmptySubpaths)
    }

    private static let commands = Set("MmZzLlHhVvCcSsQqTtAa".utf8)

    private static func valid(_ p: Vec2) -> Vec2? {
        guard abs(p.x) <= coordinateLimit, abs(p.y) <= coordinateLimit else { return nil }
        return p
    }
}

/// Accumulates subpaths the way a CGPath does.
struct PathBuilder {
    private var subpaths: [PathData] = []
    private var nodes: [BezierNode] = []
    private(set) var current = Vec2.zero
    private var start = Vec2.zero
    private var cubicControl: Vec2?
    private var quadraticControl: Vec2?

    var reflectedCubicControl: Vec2 { cubicControl.map { current * 2 - $0 } ?? current }
    var reflectedQuadraticControl: Vec2 { quadraticControl.map { current * 2 - $0 } ?? current }

    mutating func move(to p: Vec2) {
        flush(closed: false)
        nodes = [BezierNode(p)]
        current = p
        start = p
        cubicControl = nil
        quadraticControl = nil
    }

    /// After a close, drawing carries on from the closed subpath's start.
    private mutating func beginIfNeeded() {
        if nodes.isEmpty { nodes = [BezierNode(current)] }
    }

    mutating func line(to p: Vec2) {
        beginIfNeeded()
        nodes.append(BezierNode(p))
        current = p
        cubicControl = nil
        quadraticControl = nil
    }

    mutating func cubic(_ c1: Vec2, _ c2: Vec2, _ p: Vec2) {
        beginIfNeeded()
        nodes[nodes.count - 1].outPoint = c1
        nodes.append(BezierNode(inPoint: c2, anchor: p, outPoint: p))
        current = p
        cubicControl = c2
        quadraticControl = nil
    }

    mutating func quadratic(_ q: Vec2, _ p: Vec2) {
        let c1 = current + (q - current) * (2.0 / 3.0)
        let c2 = p + (q - p) * (2.0 / 3.0)
        cubic(c1, c2, p)
        cubicControl = nil
        quadraticControl = q
    }

    /// Endpoint to centre conversion from appendix F.6 of the specification,
    /// emitting one cubic per quarter turn or less.
    mutating func arc(rx: Double, ry: Double, rotation: Double, large: Bool, sweep: Bool, to p: Vec2) {
        let from = current
        if from == p { return }
        var rx = abs(rx), ry = abs(ry)
        guard rx > 1e-9, ry > 1e-9 else {
            line(to: p)
            return
        }
        let cosine = cos(rotation), sine = sin(rotation)
        let half = (from - p) / 2
        let x = cosine * half.x + sine * half.y
        let y = -sine * half.x + cosine * half.y
        let lambda = (x * x) / (rx * rx) + (y * y) / (ry * ry)
        if lambda > 1 {
            rx *= lambda.squareRoot()
            ry *= lambda.squareRoot()
        }
        // Centre in the unit circle's space, where the arc is circular.
        let ux = x / rx, uy = y / ry
        let length2 = ux * ux + uy * uy
        guard length2 > 1e-18, length2.isFinite else {
            line(to: p)
            return
        }
        var factor = max(0, 1 / length2 - 1).squareRoot()
        if large == sweep { factor = -factor }
        let cxu = factor * uy, cyu = -factor * ux
        let mid = (from + p) / 2
        let center = Vec2(cosine * cxu * rx - sine * cyu * ry + mid.x, sine * cxu * rx + cosine * cyu * ry + mid.y)

        let theta1 = atan2(uy - cyu, ux - cxu)
        let theta2 = atan2(-uy - cyu, -ux - cxu)
        var span = theta2 - theta1
        if sweep, span < 0 { span += 2 * Double.pi }
        if !sweep, span > 0 { span -= 2 * Double.pi }

        let count = max(1, min(4, Int((abs(span) / (Double.pi / 2 + 0.001)).rounded(.up))))
        let step = span / Double(count)
        let k = 4.0 / 3.0 * tan(step / 4)
        func onEllipse(_ u: Double, _ v: Double) -> Vec2 {
            Vec2(center.x + cosine * u * rx - sine * v * ry, center.y + sine * u * rx + cosine * v * ry)
        }
        for i in 0..<count {
            let a = theta1 + step * Double(i)
            let b = a + step
            let c1 = onEllipse(cos(a) - k * sin(a), sin(a) + k * cos(a))
            let c2 = onEllipse(cos(b) + k * sin(b), sin(b) - k * cos(b))
            // Land exactly on the requested end point.
            let end = i == count - 1 ? p : onEllipse(cos(b), sin(b))
            guard c1.isFinite, c2.isFinite, end.isFinite else {
                line(to: p)
                return
            }
            cubic(c1, c2, end)
        }
        cubicControl = nil
    }

    mutating func close() {
        guard !nodes.isEmpty else { return }
        // Merge an explicit return to the start into the first node.
        if nodes.count > 1, nodes[0].anchor.distance(to: nodes[nodes.count - 1].anchor) < 1e-4 {
            let last = nodes.removeLast()
            nodes[0].inPoint = last.inPoint
        }
        flush(closed: true)
        current = start
        cubicControl = nil
        quadraticControl = nil
    }

    private mutating func flush(closed: Bool) {
        if !nodes.isEmpty { subpaths.append(PathData(nodes: nodes, closed: closed)) }
        nodes = []
    }

    mutating func finish(keepingEmptySubpaths: Bool) -> [PathData] {
        flush(closed: false)
        guard !keepingEmptySubpaths else { return subpaths }
        let drawn = subpaths.filter { $0.nodes.count > 1 || $0.closed }
        return drawn.isEmpty ? Array(subpaths.suffix(1)) : drawn
    }
}
