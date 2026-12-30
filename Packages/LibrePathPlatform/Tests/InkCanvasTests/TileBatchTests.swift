import Foundation
import InkCoreGraphics
import InkGeometry
import InkModel
import QuartzCore
import Testing
@testable import InkCanvas

/// A redraw too slow to wait for is done in the background, and still reaches
/// the screen in one go.
@MainActor @Suite struct TileBatchTests {
    private let visible = Rect(x: 0, y: 0, width: 1500, height: 900)

    private func snapshot(_ color: InkColor) -> RenderSnapshot {
        var drawing = Drawing(size: Size2(1500, 900))
        drawing.layers[0].elements = [Element(id: ElementID(1), content: .path(.rectangle(visible), Style(fill: .color(color))))]
        return RenderSnapshot(drawing: drawing, textEngine: CoreTextLayoutEngine(), cache: ImageCache())
    }

    private func contents(_ grid: TileGrid) -> [ObjectIdentifier] {
        (grid.root.sublayers?.last?.sublayers ?? []).map { ObjectIdentifier($0.contents as AnyObject) }
    }

    /// A grid showing red, told that its tiles are slow to draw.
    private func slowGrid() -> TileGrid {
        let grid = TileGrid()
        grid.snapshot = snapshot(InkColor(red: 1, green: 0, blue: 0))
        grid.setPixelScale(1)
        grid.synchronousLimit = .max
        grid.update(visible: visible)
        grid.synchronousLimit = 12
        grid.millisecondsPerTile = 10_000
        return grid
    }

    private func change(_ grid: TileGrid, to color: InkColor) {
        grid.snapshot = snapshot(color)
        grid.invalidate(nil)
        grid.update(visible: visible)
    }

    @Test func slowRedrawsSwapAllTilesTogether() async throws {
        let grid = slowGrid()
        let before = contents(grid)
        #expect(before.count == 6)
        change(grid, to: InkColor(red: 0, green: 1, blue: 0))
        // A second change while the first is on its way does not hold it back.
        change(grid, to: InkColor(red: 0, green: 0, blue: 1))
        #expect(!grid.isUpToDate && contents(grid) == before)
        var seen = before
        for _ in 0..<500 where !grid.isUpToDate {
            try await Task.sleep(for: .milliseconds(10))
            let now = contents(grid)
            if now != seen {
                #expect(zip(seen, now).allSatisfy { $0 != $1 }, "tiles of different states side by side")
                seen = now
            }
        }
        #expect(grid.isUpToDate)
    }

    @Test func renderingImmediatelyDoesNotWaitForABatch() {
        let grid = slowGrid()
        change(grid, to: InkColor(red: 0, green: 1, blue: 0))
        grid.synchronousLimit = .max
        change(grid, to: InkColor(red: 0, green: 0, blue: 1))
        #expect(grid.isUpToDate)
    }

    @Test func aHoldTakesOverFromABatch() async throws {
        let grid = slowGrid()
        change(grid, to: InkColor(red: 0, green: 1, blue: 0))
        var ready = false
        grid.holdUntilReady { ready = true }
        change(grid, to: InkColor(red: 0, green: 0, blue: 1))
        for _ in 0..<500 where !ready { try await Task.sleep(for: .milliseconds(10)) }
        #expect(ready && grid.isUpToDate)
    }
}
