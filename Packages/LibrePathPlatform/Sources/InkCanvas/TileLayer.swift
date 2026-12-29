import Foundation
import InkGeometry
import QuartzCore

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
        /// Drawn, and waiting for the rest before it is shown.
        var held: (image: CGImage?, version: Int)?
        var readyVersion: Int { held?.version ?? renderedVersion }
    }

    let root = CALayer()
    /// Holds the previous resolution until the new one is complete.
    private let backdrop = CALayer()
    private let front = CALayer()
    private var tiles: [Key: Tile] = [:]
    private(set) var pixelScale = 0.0
    private var generation = 0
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
        pixelScale = scale
        generation += 1
        queue.cancelAllOperations()
    }

    func invalidate(_ dirty: Rect?) {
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
            if tile.renderedVersion != tile.version, tile.requestedVersion != tile.version {
                pending.append((key, tile))
            }
        }
        render(pending)
        showIfComplete()
    }

    private func render(_ pending: [(Key, Tile)]) {
        guard let snapshot else { return }
        let scale = pixelScale
        // Redrawing a few existing tiles is quick and avoids a flash of old content.
        let immediate = pending.count <= synchronousLimit && pending.allSatisfy { $0.1.renderedVersion >= 0 }
        for (key, tile) in pending {
            let area = rect(key)
            let version = tile.version
            tile.requestedVersion = version
            if immediate || synchronousLimit == .max {
                apply(snapshot.image(of: area, scale: scale), to: key, version: version, generation: generation)
                continue
            }
            let generation = self.generation
            queue.addOperation { [weak self] in
                let image = snapshot.image(of: area, scale: scale)
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        self?.apply(image, to: key, version: version, generation: generation)
                    }
                }
            }
        }
    }

    private func apply(_ image: CGImage?, to key: Key, version: Int, generation: Int) {
        guard generation == self.generation, let tile = tiles[key], version >= tile.renderedVersion else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        // Over an old level a tile would paint translucent objects twice, so
        // it waits until that level can be taken away.
        if isHolding || isCovered(key) {
            tile.held = (image, version)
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
        guard !tiles.isEmpty || onReady != nil,
              tiles.values.allSatisfy({ $0.readyVersion == $0.version }) else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        for tile in tiles.values {
            guard let held = tile.held else { continue }
            tile.layer.contents = held.image
            tile.renderedVersion = held.version
            tile.held = nil
        }
        backdrop.sublayers = nil
        let ready = onReady
        onReady = nil
        ready?()
    }
}
