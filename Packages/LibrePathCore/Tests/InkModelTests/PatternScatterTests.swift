import Foundation
import InkGeometry
import InkModel
import Testing

@Suite struct PatternScatterTests {
    private let size = Size2(20, 10)

    private func fill(_ scatter: PatternScatter) -> PatternFill {
        PatternFill(pattern: PatternID("mine"), scatter: scatter)
    }

    /// Where the middle of a tile ends up, measured from its cell.
    private func shift(_ fill: PatternFill, _ column: Int, _ row: Int) -> Vec2 {
        let center = Vec2(size.width / 2, size.height / 2)
        let cell = Vec2(Double(column) * size.width, Double(row) * size.height)
        return fill.cell(column: column, row: row, size: size).apply(center) - center - cell
    }

    @Test func eachAmountChangesOnlyItsOwnProperty() {
        let turned = fill(PatternScatter(turn: 0.5)).cell(column: 3, row: 2, size: size)
        #expect(abs(hypot(turned.a, turned.b) - 1) < 1e-9 && abs(turned.b) > 1e-6)
        let resized = fill(PatternScatter(resize: 0.5)).cell(column: 3, row: 2, size: size)
        #expect(abs(resized.b) < 1e-9 && abs(resized.a - 1) > 1e-6)
        let moved = fill(PatternScatter(shift: 0.5))
        #expect(moved.cell(column: 3, row: 2, size: size).a == 1)
        #expect(shift(moved, 3, 2).length > 1e-6)
        #expect(shift(fill(PatternScatter(turn: 0.5, resize: 0.5)), 3, 2).length < 1e-9)
    }

    @Test func widerNoiseMakesNeighboursFollowEachOther() {
        func step(_ noiseSize: Double) -> Double {
            let fill = fill(PatternScatter(shift: 1, noiseSize: noiseSize))
            return (-20..<20).map { (shift(fill, $0 + 1, 3) - shift(fill, $0, 3)).length }.max() ?? 0
        }
        #expect(step(10) < step(1) / 3)
    }

    @Test func seedChangesTheResultAndRepeatsIt() {
        let one = fill(PatternScatter(shift: 1, noiseSize: 4, seed: 1))
        #expect(shift(one, 5, 5) == shift(fill(PatternScatter(shift: 1, noiseSize: 4, seed: 1)), 5, 5))
        #expect(shift(one, 5, 5) != shift(fill(PatternScatter(shift: 1, noiseSize: 4, seed: 2)), 5, 5))
    }

    @Test func everyStrayTileIsDrawn() {
        let view = Rect(x: 0, y: 0, width: 100, height: 100)
        for noiseSize in [1.0, 5] {
            let fill = fill(PatternScatter(turn: 1, resize: 1, shift: 1, noiseSize: noiseSize))
            let covering = fill.cells(covering: view, size: size)
            for row in -40...50 {
                for column in -30...40 where !(covering.columns ~= column && covering.rows ~= row) {
                    let tile = fill.cell(column: column, row: row, size: size).apply(Rect(origin: .zero, size: size))
                    #expect(!tile.intersects(view))
                }
            }
        }
    }

    @Test func olderFilesKeepTheirLook() throws {
        var json = try #require(JSONSerialization.jsonObject(
            with: JSONEncoder().encode(fill(PatternScatter()))) as? [String: Any])
        json["scatter"] = nil
        json["jitter"] = 0.6
        json["seed"] = 7
        let restored = try JSONDecoder().decode(PatternFill.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(abs(restored.scatter.turn - 0.3) < 1e-9 && abs(restored.scatter.resize - 0.2) < 1e-9)
        #expect(restored.scatter.shift == 0 && restored.scatter.noiseSize == 1 && restored.scatter.seed == 7)
    }
}
