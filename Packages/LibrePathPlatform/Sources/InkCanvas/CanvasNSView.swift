#if os(macOS)
import AppKit
import InkCoreGraphics
import InkEditing
import InkGeometry
import InkModel

/// Mouse, trackpad and keyboard input for the canvas.
public final class CanvasNSView: NSView, NSTextViewDelegate {
    public let controller: CanvasController
    /// Supplies the contextual menu.
    public var menuProvider: (() -> NSMenu?)?

    private var textField: CanvasTextView?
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
        controller.onTextLayout = { [weak self] in self?.layoutTextField() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used from nibs") }

    public override var isFlipped: Bool { true }
    public override var acceptsFirstResponder: Bool { true }
    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    public override var wantsUpdateLayer: Bool { true }

    /// The area around the page: quiet, but far enough from white for the page to stand out.
    public static let surround = NSColor(name: nil) {
        $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? NSColor(white: 0.115, alpha: 1)
            : NSColor(srgbRed: 0.905, green: 0.91, blue: 0.92, alpha: 1)
    }

    public override func updateLayer() {
        layer?.backgroundColor = Self.surround.cgColor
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
        // The pressure of a trackpad is that of a click; only a pen on a tablet means the line.
        let isPen = event.subtype == .tabletPoint
        controller.pointer(phase, at: lastPointer, tapCount: max(1, event.clickCount),
                           modifiers: modifiers(event.modifierFlags), pressure: isPen ? Double(event.pressure) : 1,
                           device: isPen ? .pencil : .mouse, time: event.timestamp)
    }

    public override func mouseMoved(with event: NSEvent) {
        controller.hover(at: location(event))
    }

    public override func mouseExited(with event: NSEvent) {
        controller.hover(at: nil)
    }

    public override func mouseDown(with event: NSEvent) {
        // A click beside the text only ends the typing.
        if controller.editor.editingText != nil {
            controller.editor.endTextEditing()
            return
        }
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

    /// The wheel button pans, whichever tool is in use.
    public override func otherMouseDragged(with event: NSEvent) {
        NSCursor.closedHand.set()
        controller.pan(by: Vec2(Double(event.deltaX), Double(event.deltaY)))
    }

    public override func otherMouseUp(with event: NSEvent) {
        updateCursor()
    }

    public override func scrollWheel(with event: NSEvent) {
        let delta = Vec2(Double(event.scrollingDeltaX), Double(event.scrollingDeltaY))
        let factor = event.hasPreciseScrollingDeltas ? 1.0 : 10.0
        if !event.modifierFlags.isDisjoint(with: [.command, .option]) {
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

    // MARK: Typing

    private func layoutTextField() {
        guard let id = controller.editor.editingText, let placement = controller.textFieldPlacement else {
            if let field = textField {
                textField = nil
                field.delegate = nil
                field.removeFromSuperview()
                window?.makeFirstResponder(self)
            }
            return
        }
        if let field = textField, field.element == id {
            field.show(placement)
            return
        }
        textField?.removeFromSuperview()
        let field = CanvasTextView(element: id)
        field.delegate = self
        field.onEscape = { [weak self] in self?.controller.editor.endTextEditing() }
        field.show(placement)
        addSubview(field)
        textField = field
        window?.makeFirstResponder(field)
        field.setSelectedRange(NSRange(location: (placement.text as NSString).length, length: 0))
    }

    public func textDidChange(_ notification: Notification) {
        guard let field = textField else { return }
        controller.editor.typeText(field.string)
    }

    public func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        // Text on a path is a single line, so Return finishes it.
        if selector == #selector(NSResponder.insertNewline(_:)), controller.textFieldPlacement?.floating == true {
            controller.editor.endTextEditing()
            return true
        }
        return false
    }

    public override func menu(for event: NSEvent) -> NSMenu? {
        window?.makeFirstResponder(self)
        if controller.editor.tool.isSelection {
            controller.editor.selectForMenu(at: controller.viewport.toDocument(location(event)))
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
        case .select, .lassoSelect, .lineSelect, .directSelect: .arrow
        case .text: .iBeam
        default: .crosshair
        }
    }

    public override func cursorUpdate(with event: NSEvent) {
        updateCursor()
    }
}

/// A see-through text view laid over the drawn text: the canvas shows the
/// glyphs, this supplies the caret, selection and keyboard.
private final class CanvasTextView: NSTextView {
    private(set) var element = ElementID(0)
    var onEscape: (() -> Void)?
    private var shown: TextFieldPlacement?

    convenience init(element: ElementID) {
        self.init(frame: NSRect(x: 0, y: 0, width: 100, height: 100))
        self.element = element
        isRichText = false
        allowsUndo = true
        drawsBackground = false
        textContainerInset = .zero
        textContainer?.lineFragmentPadding = 0
        textContainer?.widthTracksTextView = true
        isVerticallyResizable = false
        isHorizontallyResizable = false
        isAutomaticQuoteSubstitutionEnabled = false
        isAutomaticDashSubstitutionEnabled = false
        insertionPointColor = .controlAccentColor
    }

    func show(_ placement: TextFieldPlacement) {
        let restyle = shown.map {
            $0.fontName != placement.fontName || $0.fontSize != placement.fontSize || $0.alignment != placement.alignment
                || $0.lineHeight != placement.lineHeight
        } ?? true
        shown = placement
        if string != placement.text { string = placement.text }
        frameRotation = 0
        frame = NSRect(x: placement.transform.tx, y: placement.transform.ty,
                       width: placement.size.width, height: placement.size.height)
        frameRotation = atan2(placement.transform.b, placement.transform.a) * 180 / .pi
        guard restyle else { return }
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = switch placement.alignment {
        case .left: .left
        case .center: .center
        case .right: .right
        }
        if !placement.floating {
            paragraph.minimumLineHeight = placement.lineHeight
            paragraph.maximumLineHeight = placement.lineHeight
        }
        let attributes: [NSAttributedString.Key: Any] = [
            .font: placement.font as NSFont, .paragraphStyle: paragraph,
            // The drawing beneath is what is read.
            .foregroundColor: placement.floating ? NSColor.labelColor : NSColor.clear,
        ]
        textStorage?.setAttributes(attributes, range: NSRange(location: 0, length: textStorage?.length ?? 0))
        typingAttributes = attributes
        if placement.floating {
            drawsBackground = true
            backgroundColor = .textBackgroundColor
            textContainerInset = NSSize(width: 12, height: 10)
        }
    }

    override func cancelOperation(_ sender: Any?) {
        onEscape?()
    }

    /// The app's Edit menu acts on objects, so typing keys are taken here first.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        guard window?.firstResponder === self, flags == .command || flags == [.command, .shift] else {
            return super.performKeyEquivalent(with: event)
        }
        switch (event.charactersIgnoringModifiers?.lowercased(), flags.contains(.shift)) {
        case ("c", false): copy(nil)
        case ("x", false): cut(nil)
        case ("v", false): paste(nil)
        case ("a", false): selectAll(nil)
        case ("z", false): undoManager?.undo()
        case ("z", true): undoManager?.redo()
        default: return super.performKeyEquivalent(with: event)
        }
        return true
    }
}
#endif
