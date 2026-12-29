import Foundation
import InkGeometry

public struct PatternID: Hashable, Sendable, Codable, Comparable {
    public var raw: String
    public init(_ raw: String) { self.raw = raw }
    public static func < (a: PatternID, b: PatternID) -> Bool { a.raw < b.raw }

    /// Unique across documents, so that pasting cannot mix two tiles up.
    public static func fresh() -> PatternID { PatternID(UUID().uuidString) }

    public init(from decoder: Decoder) throws {
        raw = try decoder.singleValueContainer().decode(String.self)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(raw)
    }
}

/// The artwork a pattern repeats. Shared by every shape filled with it.
public struct PatternTile: Hashable, Sendable, Codable {
    public var name: String
    public var elements: [Element]
    /// The repeating cell; the elements are placed with its corner at zero.
    public var size: Size2

    public init(name: String, elements: [Element], size: Size2) {
        self.name = name
        self.elements = elements
        self.size = size
    }

    /// The different colours in the artwork, in the order they are painted.
    public var colors: [InkColor] {
        var result: [InkColor] = []
        for element in elements {
            _ = element.adjustingColors(scope: .all) { color in
                if !result.contains(color) { result.append(color) }
                return color
            }
        }
        return result
    }

    public func replacing(_ color: InkColor, with other: InkColor) -> PatternTile {
        var result = self
        result.elements = elements.map { $0.adjustingColors(scope: .all) { $0 == color ? other : $0 } }
        return result
    }
}

public enum PatternLayout: String, Hashable, Sendable, Codable, CaseIterable {
    case grid, brick, hex
    /// Every other column and row is flipped, so that edges always meet.
    case mirror
}

/// How far tiles stray from their places, each by a random amount.
public struct PatternScatter: Hashable, Sendable, Codable {
    /// From 0 to 1, where 1 turns tiles by up to half a turn either way.
    public var turn: Double
    /// From 0 to 1, where 1 makes tiles up to 90 % smaller or larger.
    public var resize: Double
    /// From 0 to 1, where 1 moves tiles by up to their own size.
    public var shift: Double
    /// Size of the noise in tiles. At 1 every tile goes its own way; above
    /// that neighbours follow each other in ever wider waves.
    public var noiseSize: Double
    public var seed: UInt64

    public static let noiseSizes = 1.0...20.0

    public init(turn: Double = 0, resize: Double = 0, shift: Double = 0, noiseSize: Double = 1, seed: UInt64 = 1) {
        self.turn = turn
        self.resize = resize
        self.shift = shift
        self.noiseSize = noiseSize
        self.seed = seed
    }

    public var isOn: Bool { turn > 0 || resize > 0 || shift > 0 }

    /// Largest change of a tile's size, as a share of it.
    private var reach: Double { 0.9 * resize }

    func placement(column: Int, row: Int, size: Size2) -> Transform {
        let center = Vec2(size.width / 2, size.height / 2)
        /// From -1 to 1, different for each of a tile's properties.
        func stray(_ salt: UInt64) -> Double { 2 * noise(column, row, seed &+ salt) - 1 }
        let scale = 1 + stray(0x9E37) * reach
        return Transform.scale(scale, scale, around: center)
            .concatenating(.rotation(stray(0) * turn * .pi, around: center))
            .concatenating(.translation(Vec2(stray(0x3C6E) * shift * size.width, stray(0xDAA5) * shift * size.height)))
    }

    /// How far a tile can show outside its cell.
    func margin(for size: Size2) -> Double {
        guard isOn else { return 0 }
        let corner = hypot(size.width, size.height) / 2 * (1 + reach)
        return corner - min(size.width, size.height) / 2 + shift * max(size.width, size.height)
    }

    /// Smooth noise in 0...1: random values on a lattice, blended in between.
    private func noise(_ column: Int, _ row: Int, _ seed: UInt64) -> Double {
        guard noiseSize > 1 else { return Self.random(column, row, seed) }
        let x = Double(column) / noiseSize, y = Double(row) / noiseSize
        let left = Int(x.rounded(.down)), top = Int(y.rounded(.down))
        func ease(_ t: Double) -> Double { t * t * (3 - 2 * t) }
        let across = ease(x - Double(left)), down = ease(y - Double(top))
        func blend(_ row: Int) -> Double {
            Self.random(left, row, seed) * (1 - across) + Self.random(left + 1, row, seed) * across
        }
        return blend(top) * (1 - down) + blend(top + 1) * down
    }

    /// A repeatable value in 0..<1 for one point of the lattice.
    private static func random(_ column: Int, _ row: Int, _ seed: UInt64) -> Double {
        var x = seed &+ UInt64(bitPattern: Int64(column)) &* 0x9E3779B97F4A7C15
            &+ UInt64(bitPattern: Int64(row)) &* 0xC2B2AE3D27D4EB4F
        x = (x ^ (x >> 30)) &* 0xBF58476D1CE4E5B9
        x = (x ^ (x >> 27)) &* 0x94D049BB133111EB
        x ^= x >> 31
        return Double(x >> 11) / Double(1 << 53)
    }
}

/// One shape's use of a pattern. Where the tiles sit, how big they are and how
/// they are turned live in the style's fill transform.
public struct PatternFill: Hashable, Sendable, Codable {
    public var pattern: PatternID
    /// Space between tiles; negative values overlap them.
    public var gap: Vec2
    public var layout: PatternLayout
    public var scatter: PatternScatter

    public init(pattern: PatternID, gap: Vec2 = .zero, layout: PatternLayout = .grid,
                scatter: PatternScatter = PatternScatter()) {
        self.pattern = pattern
        self.gap = gap
        self.layout = layout
        self.scatter = scatter
    }

    private enum LegacyKeys: String, CodingKey { case jitter, seed }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        pattern = try values.decode(PatternID.self, forKey: .pattern)
        gap = try values.decode(Vec2.self, forKey: .gap)
        layout = try values.decode(PatternLayout.self, forKey: .layout)
        if let scatter = try values.decodeIfPresent(PatternScatter.self, forKey: .scatter) {
            self.scatter = scatter
        } else {
            // Files from before the amounts could be set one by one.
            let old = try decoder.container(keyedBy: LegacyKeys.self)
            let jitter = try old.decodeIfPresent(Double.self, forKey: .jitter) ?? 0
            scatter = PatternScatter(turn: jitter / 2, resize: jitter / 3,
                                     seed: try old.decodeIfPresent(UInt64.self, forKey: .seed) ?? 1)
        }
    }

    /// Distance from one column and row to the next.
    public func step(for size: Size2) -> Vec2 {
        let x = max(1, size.width + gap.x)
        let y = max(1, size.height + gap.y)
        return Vec2(x, layout == .hex ? y * (3.0).squareRoot() / 2 : y)
    }

    private func origin(column: Int, row: Int, size: Size2) -> Vec2 {
        let step = step(for: size)
        let shifted = (layout == .brick || layout == .hex) && row & 1 == 1
        return Vec2(Double(column) * step.x + (shifted ? step.x / 2 : 0), Double(row) * step.y)
    }

    /// Places the tile of one cell in pattern space.
    public func cell(column: Int, row: Int, size: Size2) -> Transform {
        var result = Transform.identity
        let center = Vec2(size.width / 2, size.height / 2)
        if layout == .mirror {
            result = .scale(column & 1 == 1 ? -1 : 1, row & 1 == 1 ? -1 : 1, around: center)
        }
        if scatter.isOn {
            result = result.concatenating(scatter.placement(column: column, row: row, size: size))
        }
        return result.concatenating(.translation(origin(column: column, row: row, size: size)))
    }

    /// The columns and rows whose tiles can show inside `rect` of pattern space.
    public func cells(covering rect: Rect, size: Size2) -> (columns: ClosedRange<Int>, rows: ClosedRange<Int>) {
        let step = step(for: size)
        let margin = scatter.margin(for: size)
        func index(_ value: Double) -> Int { Int(max(-1e7, min(1e7, value))) }
        let firstColumn = index(((rect.minX - size.width - margin - step.x / 2) / step.x).rounded(.down))
        let lastColumn = index(((rect.maxX + margin) / step.x).rounded(.up))
        let firstRow = index(((rect.minY - size.height - margin) / step.y).rounded(.down))
        let lastRow = index(((rect.maxY + margin) / step.y).rounded(.up))
        return (firstColumn...max(firstColumn, lastColumn), firstRow...max(firstRow, lastRow))
    }

    /// A block of pattern space that repeats, and the cells that show in it.
    /// Scattered tiles never repeat, so a large block of them stands in.
    public func repeatingBlock(size: Size2) -> (period: Size2, cells: [(column: Int, row: Int)]) {
        let step = step(for: size)
        let side = scatter.noiseSize > 1 ? 16 : 8
        let columns = scatter.isOn ? side : layout == .mirror ? 2 : 1
        let rows = scatter.isOn ? side : layout == .grid ? 1 : 2
        let period = Size2(Double(columns) * step.x, Double(rows) * step.y)
        let range = cells(covering: Rect(origin: .zero, size: period), size: size)
        var result: [(column: Int, row: Int)] = []
        for row in range.rows {
            for column in range.columns where result.count < 400 {
                let covered = cell(column: column, row: row, size: size)
                    .apply(Rect(origin: .zero, size: size))
                if covered.minX < period.width, covered.maxX > 0, covered.minY < period.height, covered.maxY > 0 {
                    result.append((column, row))
                }
            }
        }
        return (period, result)
    }
}

extension PatternTile {
    /// Ready-made tiles, so that patterns are of use before one is drawn.
    public static let presets: [(id: PatternID, tile: PatternTile)] = [
        (PatternID("preset.dots"), dots), (PatternID("preset.stripes"), stripes),
        (PatternID("preset.grid"), grid), (PatternID("preset.checker"), checker),
    ]

    public static func preset(_ id: PatternID) -> PatternTile? {
        presets.first { $0.id == id }?.tile
    }

    private static let ink = InkColor(white: 0.15)

    private static func block(_ rect: Rect, id: UInt64) -> Element {
        Element(id: ElementID(id), content: .path(.roundedRectangle(rect, cornerRadius: 0), Style(fill: .color(ink))))
    }

    private static var dots: PatternTile {
        let dot = Element(id: ElementID(1), content: .path(.oval(in: Rect(x: 6, y: 6, width: 8, height: 8)),
                                                           Style(fill: .color(ink))))
        return PatternTile(name: "Dots", elements: [dot], size: Size2(20, 20))
    }

    private static var stripes: PatternTile {
        PatternTile(name: "Stripes", elements: [block(Rect(x: 0, y: 0, width: 8, height: 16), id: 1)],
                    size: Size2(16, 16))
    }

    private static var grid: PatternTile {
        PatternTile(name: "Grid", elements: [block(Rect(x: 0, y: 0, width: 20, height: 1.5), id: 1),
                                             block(Rect(x: 0, y: 0, width: 1.5, height: 20), id: 2)],
                    size: Size2(20, 20))
    }

    private static var checker: PatternTile {
        PatternTile(name: "Checker", elements: [block(Rect(x: 0, y: 0, width: 10, height: 10), id: 1),
                                                block(Rect(x: 10, y: 10, width: 10, height: 10), id: 2)],
                    size: Size2(20, 20))
    }
}
