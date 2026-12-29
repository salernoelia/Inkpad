import Foundation
import InkGeometry

public struct EffectID: Hashable, Sendable, Codable {
    public var raw: UInt64
    public init(_ raw: UInt64) { self.raw = raw }

    public static func fresh() -> EffectID { EffectID(.random(in: 1...UInt64(Int64.max))) }

    public init(from decoder: Decoder) throws {
        raw = try decoder.singleValueContainer().decode(UInt64.self)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(raw)
    }
}

/// Effects on one element. Only the settings are stored; the element keeps its
/// own geometry and the result is derived when it is needed.
public struct EffectStack: Hashable, Sendable, Codable {
    /// Applied in order.
    public var effects: [Effect]
    /// Maps the space the effects work in into the document, so that turning or
    /// scaling the object takes its effects along.
    public var frame: Transform
    /// Bends the outline of the stroke instead of only its centre line.
    public var distortStroke: Bool

    public init(_ effects: [Effect] = [], frame: Transform = .identity, distortStroke: Bool = false) {
        self.effects = effects
        self.frame = frame
        self.distortStroke = distortStroke
    }

    public static let maximumEffects = 8

    /// Whether anything would look different with the stack than without.
    public var isActive: Bool { effects.contains { $0.enabled && !$0.kind.isIdentity } }
}

public struct Effect: Hashable, Sendable, Codable, Identifiable {
    public var id: EffectID
    public var enabled: Bool
    public var kind: Kind

    public init(_ kind: Kind, id: EffectID = .fresh(), enabled: Bool = true) {
        self.id = id
        self.enabled = enabled
        self.kind = kind
    }

    /// Lengths are in the space of the stack's frame.
    public enum Kind: Hashable, Sendable, Codable {
        case warp(Warp)
        case envelope(Envelope)
        /// Radians at the centre, fading to nothing at the corners of the box.
        case twirl(angle: Double)
        /// `detail` is the number of points for every 100 units of outline.
        case roughen(size: Double, detail: Double, smooth: Bool, seed: UInt64)
        /// `ridges` peaks along every segment.
        case zigzag(amplitude: Double, ridges: Int, smooth: Bool)
        /// From -1, spikes, to 1, petals.
        case puckerBloat(amount: Double)
        /// The furthest a point may stray in each direction.
        case tweak(amount: Vec2, seed: UInt64)
        case roundCorners(radius: Double)
        /// Negative distances shrink the shape.
        case offset(distance: Double, join: LineJoin)
    }
}

public enum WarpStyle: String, Hashable, Sendable, Codable, CaseIterable {
    case arc, arcLower, arcUpper, arch, bulge, shellLower, shellUpper, flag, wave, fish, rise, fisheye
    case inflate, squeeze, twist
}

public enum WarpAxis: String, Hashable, Sendable, Codable, CaseIterable {
    case horizontal, vertical
}

/// A preset distortion of the box around an object. All amounts run from -1 to 1.
public struct Warp: Hashable, Sendable, Codable {
    public var style: WarpStyle
    public var bend: Double
    /// Makes one end taller than the other.
    public var horizontal: Double
    /// Makes the bottom wider than the top.
    public var vertical: Double
    public var axis: WarpAxis

    public init(_ style: WarpStyle, bend: Double = 0.5, horizontal: Double = 0, vertical: Double = 0,
                axis: WarpAxis = .horizontal) {
        self.style = style
        self.bend = bend
        self.horizontal = horizontal
        self.vertical = vertical
        self.axis = axis
    }

    public var isIdentity: Bool { bend == 0 && horizontal == 0 && vertical == 0 }
}

/// A mesh laid over the box around an object. Moving its points bends what lies
/// between them. One column and one row is a free distortion of the corners.
public struct Envelope: Hashable, Sendable, Codable {
    public var columns: Int
    public var rows: Int
    /// `(columns + 1) × (rows + 1)` points, row by row. The box runs from 0 to 1.
    public var points: [Vec2]

    public static let maximumSide = 8

    public init(columns: Int, rows: Int, points: [Vec2]) {
        self.columns = columns
        self.rows = rows
        self.points = points
    }

    /// A mesh that leaves everything where it is.
    public init(columns: Int, rows: Int) {
        let columns = min(Self.maximumSide, max(1, columns))
        let rows = min(Self.maximumSide, max(1, rows))
        self.init(columns: columns, rows: rows, points: Self.rest(columns: columns, rows: rows))
    }

    static func rest(columns: Int, rows: Int) -> [Vec2] {
        (0...rows).flatMap { r in
            (0...columns).map { Vec2(Double($0) / Double(columns), Double(r) / Double(rows)) }
        }
    }

    public var isValid: Bool {
        (1...Self.maximumSide).contains(columns) && (1...Self.maximumSide).contains(rows)
            && points.count == (columns + 1) * (rows + 1) && points.allSatisfy(\.isFinite)
    }

    public var isIdentity: Bool { points == Self.rest(columns: columns, rows: rows) }

    public func index(column: Int, row: Int) -> Int { row * (columns + 1) + column }

    /// Position of a point when the mesh is at rest.
    public func restPoint(_ index: Int) -> Vec2 {
        Vec2(Double(index % (columns + 1)) / Double(columns), Double(index / (columns + 1)) / Double(rows))
    }

    /// Where a point of the unit box goes. Outside the box the mesh continues
    /// straight.
    public func map(_ p: Vec2) -> Vec2 {
        let (column, wx) = Self.weights(p.x, columns)
        let (row, wy) = Self.weights(p.y, rows)
        var x = 0.0
        var y = 0.0
        points.withUnsafeBufferPointer { points in
            for j in 0..<4 where wy[j] != 0 {
                let base = (row + j - 1) * (columns + 1) + column - 1
                for i in 0..<4 where wx[i] != 0 {
                    let w = wx[i] * wy[j]
                    x += points[base + i].x * w
                    y += points[base + i].y * w
                }
            }
        }
        return Vec2(x, y)
    }

    /// Catmull–Rom weights of the four points around `s`, starting one before
    /// the returned cell. Points past the edge continue the line of the last two.
    private static func weights(_ s: Double, _ count: Int) -> (cell: Int, SIMD4<Double>) {
        let scaled = s * Double(count)
        if scaled <= 0 { return (0, SIMD4(0, 1 - scaled, scaled, 0)) }
        if scaled >= Double(count) {
            let past = scaled - Double(count)
            return (count - 1, SIMD4(0, -past, 1 + past, 0))
        }
        let cell = min(count - 1, Int(scaled))
        let t = scaled - Double(cell)
        let t2 = t * t
        let t3 = t2 * t
        var w = SIMD4((-t3 + 2 * t2 - t) / 2, (3 * t3 - 5 * t2 + 2) / 2, (-3 * t3 + 4 * t2 + t) / 2, (t3 - t2) / 2)
        if cell == 0 {
            w[1] += 2 * w[0]
            w[2] -= w[0]
            w[0] = 0
        }
        if cell == count - 1 {
            w[2] += 2 * w[3]
            w[1] -= w[3]
            w[3] = 0
        }
        return (cell, w)
    }

    /// The same bend on a finer or coarser mesh.
    public func resampled(columns: Int, rows: Int) -> Envelope {
        var result = Envelope(columns: columns, rows: rows)
        if !isIdentity { result.points = result.points.map(map) }
        return result
    }

    /// A mesh that follows `warp` on a box of the given size.
    public init(_ warp: Warp, size: Size2, columns: Int, rows: Int) {
        self.init(columns: columns, rows: rows)
        let box = Rect(origin: .zero, size: size)
        guard !warp.isIdentity else { return }
        let field = WarpField(warp, box: box)
        points = points.map { p in
            let q = field.map(field.space.point(unit: p))
            return field.space.unit(q)
        }
    }
}
