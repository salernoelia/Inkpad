import CoreGraphics
import Foundation
import InkCoreGraphics
import InkEditing
import InkGeometry
import InkModel
import Observation
import QuartzCore

public enum CanvasKey: Equatable, Sendable {
    case left, right, up, down, delete, enter, escape
    case character(String)
}

/// Connects an editor to the layers on screen. Platform views own one, hand it
/// input and host `rootLayer`.
@MainActor
@Observable
public final class CanvasController {
    @ObservationIgnored public let editor: Editor
    public private(set) var viewport = Viewport()
    /// Editor changes, forwarded after the canvas has handled them.
    @ObservationIgnored public var onChange: ((ChangeSet) -> Void)?
    /// Tells the platform view to place or remove its typing view.
    @ObservationIgnored var onTextLayout: (() -> Void)?
    /// Single-key shortcuts, such as tool letters.
    @ObservationIgnored public var onCharacter: ((String) -> Bool)?
    /// Device pixels per view point.
    @ObservationIgnored public var displayScale = 2.0 {
        didSet { if displayScale != oldValue { refresh() } }
    }
    @ObservationIgnored public var handleSize: Double {
        get { overlayRenderer.handleSize }
        set { overlayRenderer.handleSize = newValue }
    }

    @ObservationIgnored public let rootLayer = CALayer()
    /// Document coordinates: page, grid, tiles and the lifted drag image.
    @ObservationIgnored private let content = CALayer()
    @ObservationIgnored private let page = CALayer()
    @ObservationIgnored private let grid = CAShapeLayer()
    @ObservationIgnored let tiles = TileGrid()
    @ObservationIgnored let lift = CALayer()
    @ObservationIgnored private let overlayRenderer = OverlayRenderer()
    @ObservationIgnored private let imageCache = ImageCache()

    private struct Lift: Equatable {
        var elements: [Element]
        var offsetting: Bool
        var scale: Double
    }

    @ObservationIgnored private var lifted: Lift?
    @ObservationIgnored private var hidden: Set<ElementID> = []
    @ObservationIgnored private var followsView = true
    @ObservationIgnored private var settleTask: Task<Void, Never>?
    @ObservationIgnored private var liftOrigin = Vec2.zero

    public init(editor: Editor) {
        self.editor = editor
        rootLayer.masksToBounds = true
        content.anchorPoint = .zero
        content.position = .zero
        lift.anchorPoint = .zero
        page.backgroundColor = InkColor.white.cgColor
        page.shadowOpacity = 0.25
        page.shadowOffset = .zero
        grid.fillColor = nil
        for layer in [page, grid, tiles.root, lift] {
            layer.actions = ["position": NSNull(), "bounds": NSNull(), "contents": NSNull(), "path": NSNull()]
        }
        content.addSublayer(page)
        content.addSublayer(grid)
        content.addSublayer(tiles.root)
        content.addSublayer(lift)
        rootLayer.addSublayer(content)
        rootLayer.addSublayer(overlayRenderer.root)
        editor.onChange = { [weak self] change in
            self?.editorDidChange(change)
        }
        rebuildSnapshot()
    }

    public var rulersVisible: Bool { editor.drawing.settings.rulersVisible }

    // MARK: Viewport

    public func setViewSize(_ size: Size2) {
        guard size != viewport.size, size.width > 0, size.height > 0 else { return }
        let previous = viewport.size
        viewport.size = size
        if followsView {
            zoomToFit()
        } else {
            // Keep the middle of the view in place, for rotation and split view.
            viewport.offset += Vec2(size.width - previous.width, size.height - previous.height) / 2
            viewportDidChange()
        }
    }

    /// Shows the whole page, and keeps doing so as the view changes size
    /// until the user zooms or scrolls.
    public func zoomToFit() {
        followsView = true
        viewport.fit(editor.drawing.bounds, maximum: 4)
        viewportDidChange()
    }

    public func zoomToActualSize() {
        zoom(by: 1 / viewport.scale)
    }

    public func zoom(by factor: Double, around anchor: Vec2? = nil) {
        followsView = false
        viewport.zoom(by: factor, around: anchor ?? Vec2(viewport.size.width, viewport.size.height) / 2)
        viewportDidChange()
    }

    /// Turns the canvas; the drawing itself is untouched.
    public func rotate(to angle: Double, around anchor: Vec2? = nil) {
        followsView = false
        viewport.rotate(to: angle, around: anchor ?? Vec2(viewport.size.width, viewport.size.height) / 2)
        viewportDidChange()
    }

    public func pan(by delta: Vec2) {
        followsView = false
        viewport.offset += delta
        viewport.constrain(to: editor.drawing.bounds)
        viewportDidChange()
    }

    private func viewportDidChange() {
        editor.viewScale = viewport.scale
        layoutContent()
        updateTiles()
        updateOverlay()
        onTextLayout?()
    }

    private func layoutContent() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        // Whole device pixels keep tiles sharp and their edges flush.
        var transform = viewport.transform
        transform.tx = (transform.tx * displayScale).rounded() / displayScale
        transform.ty = (transform.ty * displayScale).rounded() / displayScale
        content.setAffineTransform(transform)
        let bounds = editor.drawing.bounds.cgRect
        page.frame = bounds
        page.shadowRadius = 6 / viewport.scale
        page.shadowPath = CGPath(rect: page.bounds, transform: nil)
        updateGrid()
        CATransaction.commit()
    }

    private func updateGrid() {
        let settings = editor.drawing.settings
        guard settings.showGrid else {
            grid.path = nil
            return
        }
        // Thin out lines that would be closer than a few points apart.
        var spacing = settings.gridSpacing
        while spacing * viewport.scale < 6 { spacing *= 2 }
        let size = editor.drawing.size
        let path = CGMutablePath()
        var x = spacing
        while x < size.width {
            path.move(to: CGPoint(x: x, y: 0))
            path.addLine(to: CGPoint(x: x, y: size.height))
            x += spacing
        }
        var y = spacing
        while y < size.height {
            path.move(to: CGPoint(x: 0, y: y))
            path.addLine(to: CGPoint(x: size.width, y: y))
            y += spacing
        }
        grid.path = path
        grid.lineWidth = 1 / viewport.scale
        grid.strokeColor = InkColor(white: 0, alpha: 0.12).cgColor
    }

    // MARK: Tiles

    private var targetPixelScale: Double { viewport.scale * displayScale }

    private var visibleTileArea: Rect? {
        // A margin of the page around covers shadows and strokes over the edge.
        let limit = editor.drawing.bounds.expanded(by: max(editor.drawing.size.width, editor.drawing.size.height))
        return viewport.visibleDocumentRect.intersection(limit)
    }

    private func updateTiles() {
        let target = targetPixelScale
        guard target > 0, viewport.size.width > 0 else { return }
        if tiles.pixelScale == 0 {
            tiles.setPixelScale(target)
        } else if target != tiles.pixelScale {
            // Zooming only scales the existing tiles; sharpen once it settles.
            let ratio = target / tiles.pixelScale
            settleTask?.cancel()
            if ratio > 2 || ratio < 0.5 {
                tiles.setPixelScale(target)
            } else {
                settleTask = Task { [weak self] in
                    try? await Task.sleep(for: .milliseconds(120))
                    guard !Task.isCancelled, let self else { return }
                    self.tiles.setPixelScale(self.targetPixelScale)
                    self.tiles.update(visible: self.visibleTileArea)
                }
            }
        }
        tiles.update(visible: visibleTileArea)
    }

    private func rebuildSnapshot() {
        tiles.snapshot = RenderSnapshot(drawing: editor.drawing, hidden: hidden,
                                        textEngine: editor.textEngine, cache: imageCache)
    }

    // MARK: Changes

    private func editorDidChange(_ change: ChangeSet) {
        // Tiles, floating picture and handles reach the screen together.
        // Committed one by one, an object taken out of the tiles is missing
        // until its floating picture has been drawn.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        if change.documentChanged || change.redrawAll {
            hidden = Set(editor.preview.replacements.keys)
            rebuildSnapshot()
            // A dragged picture stays until the tiles show the same thing.
            if lifted != nil, editor.preview.isEmpty { holdLift() }
            tiles.invalidate(change.redrawAll || change.dirty == nil ? nil : change.dirty)
            layoutContent()
            updateTiles()
            updateLift()
        } else {
            updateLift()
        }
        updateOverlay()
        onTextLayout?()
        onChange?(change)
    }

    /// Redraws everything, for instance after a font was installed.
    public func refresh() {
        rebuildSnapshot()
        tiles.invalidate(nil)
        layoutContent()
        updateTiles()
        updateOverlay()
    }

    private func updateOverlay() {
        overlayRenderer.draw(editor.overlay(), viewport: viewport)
    }

    // MARK: Lift layer

    /// Elements being dragged are taken out of the tiles and drawn above them.
    private func updateLift() {
        let preview = editor.preview
        let replaced = Set(preview.replacements.keys)
        if replaced != hidden {
            var dirty: Rect?
            let geometry = ElementGeometry(drawing: editor.drawing, textEngine: editor.textEngine)
            for id in replaced.symmetricDifference(hidden) {
                dirty = Rect.union(dirty, editor.drawing.element(id).flatMap { geometry.styleBounds(of: $0) })
            }
            hidden = replaced
            rebuildSnapshot()
            // Never leave a moved object half erased from the tiles.
            holdLift()
            tiles.invalidate(dirty ?? .zero)
            tiles.update(visible: visibleTileArea)
        }

        guard !preview.isEmpty, let snapshot = tiles.snapshot else {
            if !tiles.isHolding { dropLift() }
            return
        }

        // Moving, resizing and turning reuse one cached picture of the
        // original objects.
        let rigid: Transform? = replaced.isEmpty ? nil
            : preview.transform ?? preview.offset.map { .translation($0) }
        let offsetting = rigid != nil
        let elements: [Element] = offsetting
            ? editor.drawing.elements(withIDs: replaced)
            : editor.drawing.allElements.compactMap { preview.replacements[$0.id] } + preview.additions
        let scale = targetPixelScale
        let next = Lift(elements: elements, offsetting: offsetting, scale: scale)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        if next != lifted {
            lifted = next
            let geometry = ElementGeometry(drawing: editor.drawing, textEngine: editor.textEngine)
            var area = Rect.union(elements.map { geometry.styleBounds(of: $0) })
            // Only as much as can come into view.
            let visible = viewport.visibleDocumentRect
            let reach = offsetting ? visible.insetBy(-visible.width, -visible.height) : visible
            area = area?.expanded(by: 2 / viewport.scale).intersection(reach)
            guard var rect = area, !rect.isEmpty else {
                lift.contents = nil
                return
            }
            var pixels = scale
            let limit = 4096.0 * 4096.0
            if rect.width * rect.height * pixels * pixels > limit {
                pixels = (limit / (rect.width * rect.height)).squareRoot()
            }
            rect.size = Size2((rect.width * pixels).rounded(.up) / pixels, (rect.height * pixels).rounded(.up) / pixels)
            let builder = DisplayListBuilder(geometry: geometry, outlineMode: editor.drawing.settings.outlineMode)
            lift.contents = snapshot.image(of: rect, scale: pixels, list: builder.build(elements))
            lift.bounds = CGRect(origin: .zero, size: rect.size.cgSize)
            liftOrigin = rect.origin
        }
        let placed = rigid ?? .identity
        lift.setAffineTransform(CGAffineTransform(a: placed.a, b: placed.b, c: placed.c, d: placed.d, tx: 0, ty: 0))
        lift.position = placed.apply(liftOrigin).cgPoint
    }

    private func holdLift() {
        tiles.holdUntilReady { [weak self] in
            guard let self, self.editor.preview.isEmpty else { return }
            self.dropLift()
        }
    }

    private func dropLift() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        lift.contents = nil
        lifted = nil
        CATransaction.commit()
    }

    // MARK: Input

    public func pointer(_ phase: PointerPhase, at point: Vec2, tapCount: Int = 1, modifiers: PointerModifiers = [],
                        pressure: Double = 1, device: PointerDevice = .mouse) {
        editor.pointer(phase, PointerEvent(viewport.toDocument(point), tapCount: tapCount, modifiers: modifiers,
                                           pressure: pressure, device: device))
    }

    /// A pointer over the canvas that is not pressed. Nil when it leaves.
    public func hover(at point: Vec2?) {
        editor.hover(at: point.map { viewport.toDocument($0) })
    }

    public func predict(_ points: [Vec2]) {
        editor.predict(points.map { viewport.toDocument($0) })
    }

    /// Keys the canvas handles itself; letters are offered to `onCharacter`.
    @discardableResult
    public func handle(_ key: CanvasKey, shift: Bool = false) -> Bool {
        let step = shift ? 10.0 : 1.0
        switch key {
        case .left: editor.perform(.nudge(Vec2(-step, 0)))
        case .right: editor.perform(.nudge(Vec2(step, 0)))
        case .up: editor.perform(.nudge(Vec2(0, -step)))
        case .down: editor.perform(.nudge(Vec2(0, step)))
        case .delete: editor.perform(.delete)
        case .enter: editor.finishPenPath()
        case .escape:
            if editor.editingText != nil {
                editor.endTextEditing()
            } else if editor.isDragging {
                editor.pointer(.cancelled, PointerEvent(.zero))
            } else if editor.isDrawingWithPen {
                editor.finishPenPath()
            } else {
                editor.perform(.selectNone)
            }
        case .character(let character):
            return onCharacter?(character) ?? false
        }
        return true
    }

    /// Draws synchronously, so that tests can inspect the result.
    public func renderImmediately() {
        tiles.synchronousLimit = .max
        refresh()
    }
}
