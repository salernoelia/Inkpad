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
    /// The viewport's zoom and turn on their own, for views that would otherwise
    /// be rebuilt with every step of a pan.
    public private(set) var zoomScale: Double = Viewport().scale
    public private(set) var rotation: Double = Viewport().rotation
    /// Whether something is being dragged on the canvas, which controls over it make way for.
    public private(set) var isMoving = false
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
    /// Above the lift: the stroke being drawn, and strokes the tiles do not show yet.
    @ObservationIgnored let inkRoot = CALayer()
    @ObservationIgnored private(set) var liveInk: LiveInk?
    @ObservationIgnored private(set) var heldInk: [LiveInk] = []
    /// Changes collected until a batch ends.
    @ObservationIgnored private var batched = ChangeSet()
    @ObservationIgnored private var batchRedrawsAll = false
    @ObservationIgnored private var batchDepth = 0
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
    /// What the preview picture was drawn for: all of the preview, and the part of it in the picture.
    @ObservationIgnored private var liftExtent: Rect?
    @ObservationIgnored private var liftRect: Rect?
    @ObservationIgnored private var liftFollow: Task<Void, Never>?
    /// The part of the drawing in view when a pattern was opened.
    @ObservationIgnored private var viewBefore: (viewport: Viewport, follows: Bool)?
    /// How far in from the top left the rulers and what is over them reach.
    @ObservationIgnored public var rulerInset = Vec2.zero

    /// What floats along the edges, for the fitted page to keep clear of.
    @ObservationIgnored public var fitInsets = ViewInsets() {
        didSet { if fitInsets != oldValue, followsView { zoomToFit() } }
    }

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
        for layer in [page, grid, tiles.root, lift, inkRoot] {
            layer.actions = ["position": NSNull(), "bounds": NSNull(), "contents": NSNull(), "path": NSNull(),
                             "sublayers": NSNull()]
        }
        content.addSublayer(page)
        content.addSublayer(grid)
        content.addSublayer(tiles.root)
        content.addSublayer(lift)
        content.addSublayer(inkRoot)
        rootLayer.addSublayer(content)
        rootLayer.addSublayer(overlayRenderer.root)
        editor.onChange = { [weak self] change in
            self?.receive(change)
        }
        editor.discardsGuide = { [weak self] axis, point in
            guard let self else { return false }
            let place = viewport.toView(point)
            return axis == .vertical ? place.x < rulerInset.x : place.y < rulerInset.y
        }
        rebuildSnapshot()
    }

    /// A drag that starts on a ruler: on the mark of a guide line it moves that
    /// line, elsewhere it pulls out a new one. `top` is the ruler along the top.
    public func ruler(_ phase: PointerPhase, top: Bool, at point: Vec2) {
        let place = viewport.toDocument(point)
        switch phase {
        case .began:
            let marks = editor.rulerGuides.enumerated().filter { ($0.element.axis == .vertical) == top }
            let near = marks.map { (index: $0.offset, distance: abs($0.element.position - $0.element.axis.position(of: place)) * viewport.scale) }
                .min { $0.distance < $1.distance }
            if let near, near.distance <= 12 {
                editor.beginGuideMove(near.index, at: place)
            } else {
                editor.beginGuide(top ? .horizontal : .vertical, at: place)
            }
        case .moved: editor.moveGuide(to: place)
        case .ended: editor.dropGuide()
        case .cancelled: editor.cancelGuide()
        }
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
        let bounds = editor.canvasBounds
        if editor.tileEdit != nil {
            // A tile is small: close up, with room around it to draw past its edges.
            viewport.fit(bounds.expanded(by: max(bounds.width, bounds.height) * 0.3), insets: fitInsets, maximum: 24)
        } else {
            viewport.fit(bounds, insets: fitInsets, maximum: 4)
        }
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
        viewport.constrain(to: editor.canvasBounds)
        viewportDidChange()
    }

    private func viewportDidChange() {
        if zoomScale != viewport.scale { zoomScale = viewport.scale }
        if rotation != viewport.rotation { rotation = viewport.rotation }
        editor.viewScale = viewport.scale
        layoutContent()
        updateTiles()
        updateOverlay()
        followWithLift()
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
        let bounds = editor.canvasBounds.cgRect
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
        let size = editor.canvasBounds.size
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
        // Further out there are tiles only where something is drawn.
        var limit = editor.canvasBounds.expanded(by: max(editor.canvasBounds.width, editor.canvasBounds.height))
        if let painted = tiles.snapshot?.paintedBounds { limit = limit.union(painted) }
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
                                        textEngine: editor.textEngine, areaEngine: editor.booleanEngine,
                                        source: editor.sourceEdit, focus: editor.focus, cache: imageCache)
    }

    // MARK: Changes

    /// Runs `body`, then brings the screen up to date once with all that it
    /// changed. For the events that arrive together, so that each of them does
    /// not draw a picture of its own.
    public func batch(_ body: () -> Void) {
        batchDepth += 1
        body()
        batchDepth -= 1
        guard batchDepth == 0, !batched.isEmpty else { return }
        let change = batched, redrawsAll = batchRedrawsAll
        batched = ChangeSet()
        batchRedrawsAll = false
        editorDidChange(change, redrawsAll: redrawsAll)
    }

    private func receive(_ change: ChangeSet) {
        guard batchDepth > 0 else { return editorDidChange(change) }
        batched.formUnion(change)
        // Without an area a change is about everything, which an area from
        // another change in the batch must not narrow down.
        if change.documentChanged, change.dirty == nil { batchRedrawsAll = true }
    }

    private func editorDidChange(_ change: ChangeSet, redrawsAll: Bool = false) {
        // Tiles, floating picture and handles reach the screen together.
        // Committed one by one, an object taken out of the tiles is missing
        // until its floating picture has been drawn.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        followTileEdit()
        updateLiveInk(documentChanged: change.documentChanged)
        if change.documentChanged || change.redrawAll {
            hidden = Set(editor.preview.replacements.keys)
            rebuildSnapshot()
            // A dragged picture stays until the tiles show the same thing.
            if lifted != nil, editor.preview.isEmpty { holdLift() }
            tiles.invalidate(redrawsAll || change.redrawAll || change.dirty == nil ? nil : change.dirty)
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

    /// Shows the tile when a pattern is opened and goes back to the same place
    /// in the drawing when it is closed.
    private func followTileEdit() {
        if editor.tileEdit != nil, viewBefore == nil {
            viewBefore = (viewport, followsView)
            zoomToFit()
        } else if editor.tileEdit == nil, let before = viewBefore {
            viewBefore = nil
            let size = viewport.size
            viewport = before.viewport
            followsView = before.follows
            if size != viewport.size { setViewSize(size) }
            viewportDidChange()
        }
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
        overlayRenderer.displayScale = displayScale
        overlayRenderer.draw(editor.overlay(), viewport: viewport)
    }

    // MARK: Lift layer

    /// Elements being dragged are taken out of the tiles and drawn above them.
    private func updateLift() {
        let preview = editor.preview
        let replaced = Set(preview.replacements.keys)
        if replaced != hidden {
            var dirty: Rect?
            let geometry = editor.geometry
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
        // Parts of a group move within it, which is another picture every time.
        let rigid: Transform? = replaced.isEmpty || !replaced.isSubset(of: editor.selection.elements) ? nil
            : preview.transform ?? preview.offset.map { .translation($0) }
        let offsetting = rigid != nil
        var elements: [Element] = offsetting
            ? editor.drawing.elements(withIDs: replaced)
            : editor.drawing.allElements.compactMap { preview.replacements[$0.id] } + preview.additions
        if let focus = editor.focus {
            // What is added has no place in the group yet.
            let added = Set(preview.additions.map(\.id))
            elements = elements.map { added.contains($0.id) ? $0 : $0.dimmed(around: focus) }
        }
        let scale = targetPixelScale
        let next = Lift(elements: elements, offsetting: offsetting, scale: scale)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        if next != lifted || !liftCoversView {
            lifted = next
            var geometry = editor.geometry
            // Coarser while something is being changed; the tiles redraw it exactly.
            geometry.tolerance = ElementGeometry.tolerance(forScale: scale, coarse: !offsetting)
            let bounds = elements.map { geometry.styleBounds(of: $0) }
            var area = Rect.union(bounds)
            liftExtent = area
            // Only as much as can come into view.
            let visible = viewport.visibleDocumentRect
            let margin = offsetting ? 1 : 0.15
            let reach = visible.insetBy(-visible.width * margin, -visible.height * margin)
            area = area?.expanded(by: 2 / viewport.scale).intersection(reach)
            guard var rect = area, !rect.isEmpty else {
                liftRect = nil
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
            lift.contents = LiftPicture.image(of: elements, bounds: bounds, in: rect, scale: pixels,
                                              builder: builder, snapshot: snapshot)
            lift.bounds = CGRect(origin: .zero, size: rect.size.cgSize)
            liftOrigin = rect.origin
            liftRect = rect
        }
        let placed = rigid ?? .identity
        lift.setAffineTransform(CGAffineTransform(a: placed.a, b: placed.b, c: placed.c, d: placed.d, tx: 0, ty: 0))
        lift.position = placed.apply(liftOrigin).cgPoint
    }

    /// Whether the preview picture holds all of the preview that is in view. A dragged picture
    /// reaches far enough around for that, and moves with what it shows.
    private var liftCoversView: Bool {
        guard lifted?.offsetting == false, let extent = liftExtent,
              let needed = extent.intersection(viewport.visibleDocumentRect), !needed.isEmpty else { return true }
        return liftRect?.insetBy(-1e-6, -1e-6).contains(needed) ?? false
    }

    /// Draws the preview again when zooming or scrolling has left it behind. Unlike the tiles this
    /// does not wait for the gesture to end, as what is missing would show as a hole in the drawing.
    private func followWithLift() {
        guard liftFollow == nil, let lifted, !lifted.offsetting, !editor.preview.isEmpty,
              lifted.scale != targetPixelScale || !liftCoversView else { return }
        liftFollow = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(90))
            guard let self else { return }
            self.liftFollow = nil
            self.updateLift()
        }
    }

    private func holdLift() {
        tiles.holdUntilReady { [weak self] in
            guard let self else { return }
            for ink in self.heldInk { ink.remove() }
            self.heldInk = []
            if self.editor.preview.isEmpty { self.dropLift() }
        }
    }

    private func dropLift() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        lift.contents = nil
        lifted = nil
        liftRect = nil
        liftExtent = nil
        CATransaction.commit()
    }

    // MARK: Live ink

    /// Draws the stroke in progress. Once it is in the drawing, its ink stays
    /// until the tiles show it; a cancelled one goes at once.
    private func updateLiveInk(documentChanged: Bool) {
        let stroke = editor.liveStroke
        if let ink = liveInk, ink.stroke !== stroke {
            liveInk = nil
            if ink.stroke.hasEnded, documentChanged {
                ink.update(scale: targetPixelScale)
                heldInk.append(ink)
                holdLift()
            } else {
                ink.remove()
            }
        }
        guard let stroke else { return }
        let ink = liveInk ?? LiveInk(stroke)
        if liveInk == nil {
            liveInk = ink
            inkRoot.addSublayer(ink.root)
        }
        ink.update(scale: targetPixelScale)
    }

    // MARK: Input

    /// Return was pressed while an image is being traced; the final shapes may still have to be made.
    public var onTraceEnd: (() -> Void)?

    public func pointer(_ phase: PointerPhase, at point: Vec2, tapCount: Int = 1, modifiers: PointerModifiers = [],
                        pressure: Double = 1, device: PointerDevice = .mouse, time: Double = 0, estimate: Int? = nil) {
        let event = PointerEvent(viewport.toDocument(point), tapCount: tapCount, modifiers: modifiers,
                                 pressure: pressure, device: device, time: time, estimate: estimate)
        if editor.tool == .freehand || editor.tool == .closedFreehand {
            // Lifting the pen changes things in several steps, shown as one.
            batch {
                editor.pointer(phase, event)
                if phase == .began { editor.startLiveStroke() }
            }
        } else {
            editor.pointer(phase, event)
        }
        if isMoving != editor.isMoving { isMoving = editor.isMoving }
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
        case .enter:
            if editor.guideLayout != nil {
                editor.finishGuideLayout()
            } else if editor.traceSession != nil {
                onTraceEnd?()
            } else if editor.simplifySession != nil {
                editor.finishSimplifySession()
            } else if editor.shapeBuilder != nil {
                editor.closeShapeBuilder(apply: true)
            } else if editor.effectSession != nil {
                editor.closeEffectSession(apply: true)
            } else if editor.sourceEdit != nil {
                editor.finishSourceEdit()
            } else if editor.focus != nil, !editor.isDrawingWithPen {
                editor.leaveFocus()
            } else if editor.tileEdit != nil, !editor.isDrawingWithPen {
                editor.finishTileEdit()
            } else {
                editor.finishPenPath()
            }
        case .escape:
            if editor.editingText != nil {
                editor.endTextEditing()
            } else if editor.isDragging {
                editor.pointer(.cancelled, PointerEvent(.zero))
            } else if editor.guideLayout != nil {
                editor.finishGuideLayout(apply: false)
            } else if editor.traceSession != nil {
                editor.finishTraceSession(apply: false)
            } else if editor.simplifySession != nil {
                editor.finishSimplifySession(apply: false)
            } else if editor.shapeBuilder != nil {
                editor.closeShapeBuilder(apply: false)
            } else if editor.effectSession != nil {
                editor.closeEffectSession(apply: false)
            } else if editor.sourceEdit != nil {
                editor.finishSourceEdit()
            } else if editor.isDrawingWithPen {
                editor.finishPenPath()
            } else if editor.focus != nil {
                editor.leaveFocus()
            } else if editor.tileEdit != nil, editor.selection.isEmpty {
                editor.finishTileEdit()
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
