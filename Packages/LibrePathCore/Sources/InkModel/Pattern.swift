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
}

public enum PatternLayout: String, Hashable, Sendable, Codable, CaseIterable {
    case grid, brick, hex
    /// Every other column and row is flipped, so that edges always meet.
    case mirror
}

/// One shape's use of a pattern. Where the tiles sit, how big they are and how
/// they are turned live in the style's fill transform.
public struct PatternFill: Hashable, Sendable, Codable {
    public var pattern: PatternID
    /// Space between tiles; negative values overlap them.
    public var gap: Vec2
    public var layout: PatternLayout
    /// From 0 to 1: how much each tile is turned and resized at random.
    public var jitter: Double
    public var seed: UInt64

    public init(pattern: PatternID, gap: Vec2 = .zero, layout: PatternLayout = .grid, jitter: Double = 0,
                seed: UInt64 = 1) {
        self.pattern = pattern
        self.gap = gap
        self.layout = layout
        self.jitter = jitter
        self.seed = seed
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
        if jitter > 0 {
            let turn = (Self.noise(column, row, seed) - 0.5) * jitter * .pi
            let resize = 1 + (Self.noise(column, row, seed &+ 0x9E37) - 0.5) * jitter * 0.6
            result = result.concatenating(.scale(resize, resize, around: center))
                .concatenating(.rotation(turn, around: center))
        }
        return result.concatenating(.translation(origin(column: column, row: row, size: size)))
    }

    /// The columns and rows whose tiles can show inside `rect` of pattern space.
    public func cells(covering rect: Rect, size: Size2) -> (columns: ClosedRange<Int>, rows: ClosedRange<Int>) {
        let step = step(for: size)
        // Turned and enlarged tiles reach past their cell.
        let margin = jitter > 0 ? max(size.width, size.height) * jitter : 0
        func index(_ value: Double) -> Int { Int(max(-1e7, min(1e7, value))) }
        let firstColumn = index(((rect.minX - size.width - margin - step.x / 2) / step.x).rounded(.down))
        let lastColumn = index(((rect.maxX + margin) / step.x).rounded(.up))
        let firstRow = index(((rect.minY - size.height - margin) / step.y).rounded(.down))
        let lastRow = index(((rect.maxY + margin) / step.y).rounded(.up))
        return (firstColumn...max(firstColumn, lastColumn), firstRow...max(firstRow, lastRow))
    }

    /// A block of pattern space that repeats, and the cells that show in it.
    /// Jittered tiles never repeat, so a large block of them stands in.
    public func repeatingBlock(size: Size2) -> (period: Size2, cells: [(column: Int, row: Int)]) {
        let step = step(for: size)
        let columns = jitter > 0 ? 8 : layout == .mirror ? 2 : 1
        let rows = jitter > 0 ? 8 : layout == .grid ? 1 : 2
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

    /// A repeatable value in 0..<1 for one cell.
    private static func noise(_ column: Int, _ row: Int, _ seed: UInt64) -> Double {
        var x = seed &+ UInt64(bitPattern: Int64(column)) &* 0x9E3779B97F4A7C15
            &+ UInt64(bitPattern: Int64(row)) &* 0xC2B2AE3D27D4EB4F
        x = (x ^ (x >> 30)) &* 0xBF58476D1CE4E5B9
        x = (x ^ (x >> 27)) &* 0x94D049BB133111EB
        x ^= x >> 31
        return Double(x >> 11) / Double(1 << 53)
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
