#if os(macOS)
import AppKit
import InkCoreGraphics
import InkEditing
import InkGeometry

/// Mouse, trackpad and keyboard input for the canvas.
public final class CanvasNSView: NSView {
    public let controller: CanvasController
    /// Supplies the contextual menu.
    public var menuProvider: (() -> NSMenu?)?

    private var spaceHeld = false
    private var panning = false
    private var lastDrag: NSPoint?
    private var lastPointer = Vec2.zero

    public init(controller: CanvasController) {
        self.controller = controller
        super.init(frame: .zero)
        wantsLayer = true
        layer?.addSublayer(controller.rootLayer)
        setAccessibilityElement(true)
        setAccessibilityRole(.layoutArea)
        setAccessibilityLabel(String(localized: "Drawing canvas"))
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeInKeyWindow, .inVisibleRect, .cursorUpdate, .mouseMoved,
                                                             .mouseEnteredAndExited],
                                       owner: self))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used from nibs") }

    public override var isFlipped: Bool { true }
    public override var acceptsFirstResponder: Bool { true }
    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    public override var wantsUpdateLayer: Bool { true }

    public override func updateLayer() {
        layer?.backgroundColor = NSColor.underPageBackgroundColor.cgColor
    }

    public override func layout() {
        super.layout()
        controller.rootLayer.frame = bounds
        controller.displayScale = Double(window?.backingScaleFactor ?? 2)
        controller.setViewSize(Size2(bounds.size))
    }

    public override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        controller.displayScale = Double(window?.backingScaleFactor ?? 2)
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.makeFirstResponder(self)
    }

    private func location(_ event: NSEvent) -> Vec2 {
        Vec2(convert(event.locationInWindow, from: nil))
    }

    private func modifiers(_ flags: NSEvent.ModifierFlags) -> PointerModifiers {
        var result: PointerModifiers = []
        if flags.contains(.shift) { result.insert(.shift) }
        if flags.contains(.option) { result.insert(.option) }
        if flags.contains(.control) { result.insert(.control) }
        return result
    }

    private func send(_ phase: PointerPhase, _ event: NSEvent) {
        lastPointer = location(event)
        controller.pointer(phase, at: lastPointer, tapCount: max(1, event.clickCount),
                           modifiers: modifiers(event.modifierFlags), pressure: Double(event.pressure))
    }

    public override func mouseMoved(with event: NSEvent) {
        controller.hover(at: location(event))
    }

    public override func mouseExited(with event: NSEvent) {
        controller.hover(at: nil)
    }

    public override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        if spaceHeld {
            panning = true
            lastDrag = event.locationInWindow
            NSCursor.closedHand.set()
        } else {
            send(.began, event)
        }
    }

    public override func mouseDragged(with event: NSEvent) {
        if panning, let last = lastDrag {
            let now = event.locationInWindow
            controller.pan(by: Vec2(now.x - last.x, last.y - now.y))
            lastDrag = now
        } else {
            send(.moved, event)
        }
    }

    public override func mouseUp(with event: NSEvent) {
        if panning {
            panning = false
            updateCursor()
        } else {
            send(.ended, event)
        }
    }

    public override func scrollWheel(with event: NSEvent) {
        let delta = Vec2(Double(event.scrollingDeltaX), Double(event.scrollingDeltaY))
        let factor = event.hasPreciseScrollingDeltas ? 1.0 : 10.0
        if event.modifierFlags.contains(.command) {
            controller.zoom(by: exp(delta.y * factor / 200), around: location(event))
        } else {
            controller.pan(by: delta * factor)
        }
    }

    public override func magnify(with event: NSEvent) {
        controller.zoom(by: 1 + Double(event.magnification), around: location(event))
    }

    public override func smartMagnify(with event: NSEvent) {
        controller.zoomToFit()
    }

    public override func keyDown(with event: NSEvent) {
        if event.keyCode == 49 {  // space
            if !event.isARepeat {
                spaceHeld = true
                updateCursor()
            }
            return
        }
        let key: CanvasKey? = switch event.keyCode {
        case 123: .left
        case 124: .right
        case 125: .down
        case 126: .up
        case 51, 117: .delete
        case 36, 76: .enter
        case 53: .escape
        default:
            event.modifierFlags.intersection([.command, .control]).isEmpty
                ? event.charactersIgnoringModifiers.map { .character($0.lowercased()) } : nil
        }
        if let key, controller.handle(key, shift: event.modifierFlags.contains(.shift)) { return }
        super.keyDown(with: event)
    }

    public override func keyUp(with event: NSEvent) {
        if event.keyCode == 49 {
            spaceHeld = false
            updateCursor()
        } else {
            super.keyUp(with: event)
        }
    }

    /// Pressing Shift or Option mid-drag takes effect at once.
    public override func flagsChanged(with event: NSEvent) {
        super.flagsChanged(with: event)
        if controller.editor.isDragging {
            controller.pointer(.moved, at: lastPointer, modifiers: modifiers(event.modifierFlags))
        }
    }

    public override func menu(for event: NSEvent) -> NSMenu? {
        // Right-clicking an unselected object selects it first.
        if controller.editor.tool.isSelection {
            let point = location(event)
            if controller.editor.selection.isEmpty {
                controller.pointer(.began, at: point)
                controller.pointer(.ended, at: point)
            }
        }
        return menuProvider?()
    }

    private func updateCursor() {
        if spaceHeld {
            NSCursor.openHand.set()
        } else {
            cursor.set()
        }
    }

    private var cursor: NSCursor {
        switch controller.editor.tool {
        case .select, .groupSelect: .arrow
        case .text: .iBeam
        default: .crosshair
        }
    }

    public override func cursorUpdate(with event: NSEvent) {
        updateCursor()
    }
}
#endif
