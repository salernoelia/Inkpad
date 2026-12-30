import Foundation
import InkGeometry
import QuartzCore
import Synchronization

/// A grid of bitmap tiles in document coordinates. Panning and zooming only
/// move the parent layer; tiles are redrawn when content or resolution change.
@MainActor
final class TileGrid {
    static let tilePixels = 512.0

    struct Key: Hashable {
        var column: Int
        var row: Int
    }

    private final class Tile {
        let layer = CALayer()
        /// Rises with every invalidation so that late renders are dropped.
        var version = 0
        var renderedVersion = -1
        var requestedVersion = -1
        /// Drawn, and waiting for the rest before it is shown. `change` tells
        /// which state of the drawing is in the picture.
        var held: (image: CGImage?, version: Int, change: Int)?
        var readyVersion: Int { held?.version ?? renderedVersion }
    }

    let root = CALayer()
    /// Holds the previous resolution until the new one is complete.
    private let backdrop = CALayer()
    private let front = CALayer()
    private var tiles: [Key: Tile] = [:]
    private(set) var pixelScale = 0.0
    private var generation = 0
    /// Rises with every invalidation.
    private var change = 0
    /// Shown tiles being redrawn in the background, to be swapped all at once.
    /// Changes made meanwhile wait for the next round, so that a stream of
    /// them cannot keep the screen from ever being updated.
    private var batch: (change: Int, tiles: [(key: Key, tile: Tile, version: Int)])?
    /// A running average of what one tile takes to draw.
    var millisecondsPerTile = 0.0
    /// Longer than this, the main thread is not kept waiting.
    private static let longestWait = 50.0
    private let queue: OperationQueue = {
        let queue = OperationQueue()
        queue.qualityOfService = .userInteractive
        queue.maxConcurrentOperationCount = max(2, ProcessInfo.processInfo.activeProcessorCount - 2)
        return queue
    }()

    /// Small updates are drawn immediately so that nothing flickers.
    var synchronousLimit = 12
    var snapshot: RenderSnapshot?
    private var onReady: (() -> Void)?

    /// Changes to the grid must never fade: a fade reads as a flicker.
    private static let still: [String: any CAAction] = [
        "contents": NSNull(), "sublayers": NSNull(), "onOrderIn": NSNull(), "onOrderOut": NSNull(),
        "position": NSNull(), "bounds": NSNull(),
    ]

    init() {
        root.addSublayer(backdrop)
        root.addSublayer(front)
        backdrop.actions = Self.still
        front.actions = Self.still
    }

    var tileSpan: Double { Self.tilePixels / pixelScale }

    private func rect(_ key: Key) -> Rect {
        Rect(x: Double(key.column) * tileSpan, y: Double(key.row) * tileSpan, width: tileSpan, height: tileSpan)
    }

    var tileCount: Int { tiles.count }
    var isUpToDate: Bool { tiles.values.allSatisfy { $0.renderedVersion == $0.version } }
    var isHolding: Bool { onReady != nil }

    /// Shows the next changes all together, then runs `ready` in the same
    /// frame. Used to swap a dragged object in and out of the tiles.
    func holdUntilReady(_ ready: @escaping () -> Void) {
        onReady = ready
    }

    /// Switches resolution, keeping the old tiles on screen meanwhile.
    func setPixelScale(_ scale: Double) {
        guard scale != pixelScale, scale > 0 else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        // Whatever is on screen stays there, even from a level left half done.
        let shown = tiles.values.map(\.layer).filter { $0.contents != nil }
        if !shown.isEmpty {
            backdrop.sublayers = (backdrop.sublayers ?? []) + shown
        }
        front.sublayers = nil
        tiles = [:]
        batch = nil
        // What a tile costs depends much on how large it is in the document.
        millisecondsPerTile = 0
        pixelScale = scale
        generation += 1
        queue.cancelAllOperations()
    }

    func invalidate(_ dirty: Rect?) {
        change += 1
        for (key, tile) in tiles where dirty.map({ $0.intersects(rect(key)) }) ?? true {
            tile.version += 1
        }
    }

    /// Creates and renders what is needed to cover `visible`.
    func update(visible: Rect?) {
        guard pixelScale > 0, snapshot != nil else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        // A hold shows everything together itself, and tests want it all now.
        if isHolding || synchronousLimit == .max { batch = nil }
        if let visible {
            for layer in backdrop.sublayers ?? [] where !layer.frame.intersects(visible.cgRect) {
                layer.removeFromSuperlayer()
            }
        }
        var wanted: Set<Key> = []
        if let visible, visible.width > 0, visible.height > 0 {
            let columns = Int((visible.minX / tileSpan).rounded(.down))...Int((visible.maxX / tileSpan).rounded(.down))
            let rows = Int((visible.minY / tileSpan).rounded(.down))...Int((visible.maxY / tileSpan).rounded(.down))
            // Guards against absurd values from a degenerate viewport.
            if columns.count * rows.count <= 1024 {
                for column in columns {
                    for row in rows { wanted.insert(Key(column: column, row: row)) }
                }
            }
        }
        for (key, tile) in tiles where !wanted.contains(key) {
            tile.layer.removeFromSuperlayer()
            tiles[key] = nil
        }
        var pending: [(Key, Tile)] = []
        for key in wanted {
            let tile: Tile
            if let existing = tiles[key] {
                tile = existing
            } else {
                tile = Tile()
                tile.layer.frame = rect(key).cgRect
                tile.layer.magnificationFilter = .linear
                tile.layer.actions = Self.still
                // Neighbouring tiles must meet exactly: softened edges let the
                // page show through as a hairline.
                tile.layer.edgeAntialiasingMask = []
                front.addSublayer(tile.layer)
                tiles[key] = tile
            }
            // While a batch is on its way, further changes to what is shown wait for it.
            if tile.renderedVersion != tile.version, tile.requestedVersion != tile.version,
               batch == nil || tile.renderedVersion < 0 {
                pending.append((key, tile))
            }
        }
        render(pending)
        showIfComplete()
    }

    private func render(_ pending: [(Key, Tile)]) {
        guard let snapshot, !pending.isEmpty else { return }
        let scale = pixelScale
        let generation = self.generation
        let change = self.change
        // Redrawing a few existing tiles is quick and avoids a flash of old content.
        let shown = pending.allSatisfy { $0.1.renderedVersion >= 0 }
        var immediate = pending.count <= synchronousLimit && shown
        if shown, synchronousLimit != .max {
            let rounds = (Double(pending.count) / Double(ProcessInfo.processInfo.activeProcessorCount)).rounded(.up)
            if millisecondsPerTile * rounds > Self.longestWait { immediate = false }
            // Shown tiles redrawn in the background swap together, so that an
            // edit never appears piece by piece. A hold already does that.
            if !immediate, !isHolding { batch = (change, pending.map { ($0.0, $0.1, $0.1.version) }) }
        }
        for (_, tile) in pending { tile.requestedVersion = tile.version }
        if immediate || synchronousLimit == .max {
            // Side by side, so that the wait is for the slowest and not for the sum.
            let areas = pending.map { rect($0.0) }
            let drawn = Mutex([(image: CGImage?, time: Double)](repeating: (nil, 0), count: areas.count))
            DispatchQueue.concurrentPerform(iterations: areas.count) { @Sendable index in
                let result = Self.draw(snapshot, areas[index], scale)
                drawn.withLock { $0[index] = result }
            }
            let versions = pending.map { $0.1.version }
            for (index, result) in drawn.withLock({ $0 }).enumerated() {
                let (key, tile) = pending[index]
                note(result.time)
                apply(result.image, to: key, ObjectIdentifier(tile), version: versions[index], change: change,
                      generation: generation)
            }
            return
        }
        for (key, tile) in pending {
            let area = rect(key)
            let version = tile.version
            let identity = ObjectIdentifier(tile)
            queue.addOperation { [weak self] in
                let result = Self.draw(snapshot, area, scale)
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        guard let self, generation == self.generation else { return }
                        self.note(result.time)
                        self.apply(result.image, to: key, identity, version: version, change: change,
                                   generation: generation)
                    }
                }
            }
        }
    }

    private nonisolated static func draw(_ snapshot: RenderSnapshot, _ area: Rect,
                                         _ scale: Double) -> (image: CGImage?, time: Double) {
        let start = DispatchTime.now().uptimeNanoseconds
        let image = snapshot.image(of: area, scale: scale)
        return (image, Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6)
    }

    private func note(_ milliseconds: Double) {
        millisecondsPerTile = millisecondsPerTile == 0 ? milliseconds : millisecondsPerTile * 0.8 + milliseconds * 0.2
    }

    private func apply(_ image: CGImage?, to key: Key, _ identity: ObjectIdentifier, version: Int, change: Int,
                       generation: Int) {
        // Renders can finish out of order, and an older one must not replace a
        // newer. A tile dropped and made again starts over, and must not take
        // what was drawn for the one before.
        guard generation == self.generation, let tile = tiles[key], ObjectIdentifier(tile) == identity,
              version >= tile.readyVersion else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        // Over an old level a tile would paint translucent objects twice, so
        // it waits until that level can be taken away.
        if isHolding || batch != nil || isCovered(key) {
            tile.held = (image, version, change)
        } else {
            tile.layer.contents = image
            tile.renderedVersion = version
        }
        showIfComplete()
        CATransaction.commit()
    }

    private func isCovered(_ key: Key) -> Bool {
        let area = rect(key).cgRect.insetBy(dx: 0.01, dy: 0.01)
        return backdrop.sublayers?.contains { $0.frame.intersects(area) } ?? false
    }

    /// Once every tile is drawn, shows the held ones and drops the old level.
    private func showIfComplete() {
        if batch != nil {
            showBatchIfComplete()
            return
        }
        guard !tiles.isEmpty || onReady != nil,
              tiles.values.allSatisfy({ $0.readyVersion == $0.version }) else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        for tile in tiles.values { show(tile) }
        backdrop.sublayers = nil
        let ready = onReady
        onReady = nil
        ready?()
    }

    private func show(_ tile: Tile) {
        guard let held = tile.held else { return }
        tile.layer.contents = held.image
        tile.renderedVersion = held.version
        tile.held = nil
    }

    private func showBatchIfComplete() {
        // Tiles that went out of view are not waited for.
        guard let batch, batch.tiles.allSatisfy({ tiles[$0.key] !== $0.tile || $0.tile.readyVersion >= $0.version })
        else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        // New tiles drawn from a later state stay back until the rest has caught up.
        for tile in tiles.values where (tile.held?.change ?? .max) <= batch.change { show(tile) }
        self.batch = nil
        // Now for what changed while this was drawn.
        render(tiles.compactMap { key, tile in
            tile.renderedVersion != tile.version && tile.requestedVersion != tile.version ? (key, tile) : nil
        })
        showIfComplete()
    }
}
