#if os(iOS)
import InkCoreGraphics
import InkEditing
import InkGeometry
import InkModel
import UIKit

/// Touch, Pencil, trackpad and keyboard input for the canvas.
public final class CanvasUIView: UIView, UIGestureRecognizerDelegate, UIPencilInteractionDelegate,
    UITextViewDelegate {
    public let controller: CanvasController
    /// Pencil double tap or squeeze.
    public var onPencilAction: (() -> Void)?

    private var textField: CanvasTextView?
    private var keyboard = CGRect.null
    private var drawingTouch: UITouch?
    private var restingTouches: Set<UITouch> = []
    private var travel: CGFloat = 0
    private var panRecognizer: UIPanGestureRecognizer!
    private var pinchRecognizer: UIPinchGestureRecognizer!
    private var rotationRecognizer: UIRotationGestureRecognizer!
    /// The canvas angle when the fingers started turning, and how far they
    /// went before it was clear that they meant to.
    private var turnStart = 0.0
    private var twist = Twist()
    private lazy var alignment = UICanvasFeedbackGenerator(view: self)

    public init(controller: CanvasController) {
        self.controller = controller
        super.init(frame: .zero)
        isMultipleTouchEnabled = true
        backgroundColor = .systemGroupedBackground
        layer.addSublayer(controller.rootLayer)
        controller.handleSize = 11

        panRecognizer = UIPanGestureRecognizer(target: self, action: #selector(pan))
        panRecognizer.minimumNumberOfTouches = 2
        panRecognizer.allowedScrollTypesMask = .all
        pinchRecognizer = UIPinchGestureRecognizer(target: self, action: #selector(pinch))
        rotationRecognizer = UIRotationGestureRecognizer(target: self, action: #selector(rotate))
        for recognizer in [panRecognizer!, pinchRecognizer!, rotationRecognizer!] as [UIGestureRecognizer] {
            recognizer.delegate = self
            // Only fingers and trackpads move the canvas. A Pencil beside a
            // resting finger would otherwise swing it round.
            recognizer.allowedTouchTypes = [UITouch.TouchType.direct, .indirect, .indirectPointer]
                .map { NSNumber(value: $0.rawValue) }
            addGestureRecognizer(recognizer)
        }
        // Trackpad pointers and hovering Pencils.
        addGestureRecognizer(UIHoverGestureRecognizer(target: self, action: #selector(hover)))
        // Two fingers tap to undo, three to redo, as in other drawing apps.
        for (fingers, action) in [(2, #selector(undoTap)), (3, #selector(redoTap))] {
            let tap = UITapGestureRecognizer(target: self, action: action)
            tap.numberOfTouchesRequired = fingers
            tap.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
            tap.delegate = self
            addGestureRecognizer(tap)
        }
        let pencil = UIPencilInteraction()
        pencil.delegate = self
        addInteraction(pencil)

        accessibilityLabel = String(localized: "Drawing canvas")
        isAccessibilityElement = true
        accessibilityTraits = .allowsDirectInteraction

        controller.onTextLayout = { [weak self] in self?.layoutTextField() }
        NotificationCenter.default.addObserver(self, selector: #selector(keyboardMoved),
                                               name: UIResponder.keyboardDidShowNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(keyboardHid),
                                               name: UIResponder.keyboardDidHideNotification, object: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used from storyboards") }

    public override var canBecomeFirstResponder: Bool { true }
    /// The system's three-finger edit gestures would compete with our taps.
    public override var editingInteractionConfiguration: UIEditingInteractionConfiguration { .none }

    public override func layoutSubviews() {
        super.layoutSubviews()
        controller.rootLayer.frame = bounds
        controller.displayScale = Double(traitCollection.displayScale)
        controller.setViewSize(Size2(bounds.size))
    }

    // MARK: Keyboard

    public override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        // Letters typed into text are not tool shortcuts.
        if textField != nil { return super.pressesBegan(presses, with: event) }
        var unhandled: Set<UIPress> = []
        for press in presses {
            guard let key = press.key, key.modifierFlags.intersection([.command, .control]).isEmpty else {
                unhandled.insert(press)
                continue
            }
            let mapped: CanvasKey = switch key.keyCode {
            case .keyboardLeftArrow: .left
            case .keyboardRightArrow: .right
            case .keyboardUpArrow: .up
            case .keyboardDownArrow: .down
            case .keyboardDeleteOrBackspace, .keyboardDeleteForward: .delete
            case .keyboardReturnOrEnter, .keypadEnter: .enter
            case .keyboardEscape: .escape
            default: .character(key.charactersIgnoringModifiers.lowercased())
            }
            if !controller.handle(mapped, shift: key.modifierFlags.contains(.shift)) { unhandled.insert(press) }
        }
        if !unhandled.isEmpty { super.pressesBegan(unhandled, with: event) }
    }

    // MARK: Drawing

    private func modifiers(_ event: UIEvent?) -> PointerModifiers {
        var result: PointerModifiers = []
        let flags = event?.modifierFlags ?? []
        if flags.contains(.shift) { result.insert(.shift) }
        if flags.contains(.alternate) { result.insert(.option) }
        if flags.contains(.control) { result.insert(.control) }
        if !restingTouches.isEmpty { result.insert(.secondaryTouch) }
        return result
    }

    private func send(_ phase: PointerPhase, _ touch: UITouch, _ event: UIEvent?) {
        let device: PointerDevice = switch touch.type {
        case .pencil: .pencil
        case .indirectPointer: .mouse
        default: .touch
        }
        // A Pencil sends its force a little later than its place.
        let estimate = touch.estimatedPropertiesExpectingUpdates.contains(.force) ? touch.estimationUpdateIndex?.intValue : nil
        controller.pointer(phase, at: Vec2(touch.preciseLocation(in: self)), tapCount: touch.tapCount,
                           modifiers: modifiers(event), pressure: pressure(touch), device: device,
                           time: touch.timestamp, estimate: estimate)
    }

    private func pressure(_ touch: UITouch) -> Double {
        guard touch.type == .pencil, touch.maximumPossibleForce > 0 else { return 1 }
        // Nobody writes with all the force a Pencil can measure.
        return min(1, Double(touch.force / touch.maximumPossibleForce) / 0.6)
    }

    public override func touchesEstimatedPropertiesUpdated(_ touches: Set<UITouch>) {
        for touch in touches {
            guard let estimate = touch.estimationUpdateIndex?.intValue else { continue }
            controller.editor.refinePressure(estimate, to: pressure(touch))
        }
    }

    public override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        // The typing view passes its touches up the chain; they are its own.
        guard touches.contains(where: { $0.view === self }) else { return }
        // A tap beside the text only ends the typing.
        if controller.editor.editingText != nil {
            controller.editor.endTextEditing()
            return
        }
        becomeFirstResponder()
        for touch in touches {
            if let current = drawingTouch {
                // A Pencil takes over from a resting hand.
                if touch.type == .pencil, current.type != .pencil {
                    controller.editor.pointer(.cancelled, PointerEvent(.zero))
                    restingTouches.insert(current)
                } else {
                    restingTouches.insert(touch)
                    continue
                }
            }
            drawingTouch = touch
            travel = 0
            send(.began, touch, event)
        }
    }

    public override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = drawingTouch, touches.contains(touch) else { return }
        let location = touch.location(in: self)
        let previous = touch.previousLocation(in: self)
        travel += hypot(location.x - previous.x, location.y - previous.y)
        // Coalesced samples keep fast freehand strokes smooth. They are drawn
        // together with where the touch is expected to go.
        controller.batch {
            for sample in event?.coalescedTouches(for: touch) ?? [touch] {
                send(.moved, sample, event)
            }
            controller.predict((event?.predictedTouches(for: touch) ?? []).map { Vec2($0.preciseLocation(in: self)) })
        }
    }

    public override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        if let touch = drawingTouch, touches.contains(touch) {
            send(.ended, touch, event)
            drawingTouch = nil
        }
        restingTouches.subtract(touches)
    }

    public override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        if let touch = drawingTouch, touches.contains(touch) {
            send(.cancelled, touch, event)
            drawingTouch = nil
        }
        restingTouches.subtract(touches)
    }

    // MARK: Typing

    private func layoutTextField() {
        guard let id = controller.editor.editingText, let placement = controller.textFieldPlacement else {
            if let field = textField {
                textField = nil
                field.delegate = nil
                field.removeFromSuperview()
                becomeFirstResponder()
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
        field.becomeFirstResponder()
        field.selectedRange = NSRange(location: (placement.text as NSString).length, length: 0)
    }

    public func textViewDidChange(_ textView: UITextView) {
        controller.editor.typeText(textView.text)
        revealCaret()
    }

    public func textViewDidEndEditing(_ textView: UITextView) {
        if textView === textField { controller.editor.endTextEditing() }
    }

    public func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
        // Text on a path is a single line, so Return finishes it.
        if text == "\n", controller.textFieldPlacement?.floating == true {
            controller.editor.endTextEditing()
            return false
        }
        return true
    }

    @objc private func keyboardMoved(_ notification: Notification) {
        guard let frame = notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
        keyboard = frame
        revealCaret()
    }

    @objc private func keyboardHid() {
        keyboard = .null
    }

    /// Scrolls the canvas so that the keyboard does not cover what is typed.
    private func revealCaret() {
        guard let field = textField, let end = field.selectedTextRange?.end, !keyboard.isNull, window != nil else { return }
        let caret = convert(field.caretRect(for: end), from: field)
        let hidden = caret.maxY + 32 - convert(keyboard, from: nil).minY
        if hidden > 0, hidden.isFinite { controller.pan(by: Vec2(0, -Double(hidden))) }
    }

    @objc private func hover(_ recognizer: UIHoverGestureRecognizer) {
        switch recognizer.state {
        case .began, .changed: controller.hover(at: Vec2(recognizer.location(in: self)))
        default: controller.hover(at: nil)
        }
    }

    // MARK: Navigation

    public override func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
        // Once a drag is clearly under way, a second finger is a modifier.
        if recognizer is UITapGestureRecognizer {
            // Fingers resting beside a working Pencil are not commands.
            if drawingTouch?.type == .pencil { return false }
        } else if !navigates(recognizer) {
            return true
        } else if drawingTouch?.type == .pencil {
            // The other hand resting on the screen is not a gesture.
            return false
        }
        return drawingTouch == nil || travel < 24
    }

    public func gestureRecognizer(_ recognizer: UIGestureRecognizer,
                                  shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        navigates(recognizer) && navigates(other)
    }

    private func navigates(_ recognizer: UIGestureRecognizer) -> Bool {
        recognizer === panRecognizer || recognizer === pinchRecognizer || recognizer === rotationRecognizer
    }

    @objc private func undoTap() {
        controller.editor.undo()
    }

    @objc private func redoTap() {
        controller.editor.redo()
    }

    @objc private func pan(_ recognizer: UIPanGestureRecognizer) {
        let delta = recognizer.translation(in: self)
        recognizer.setTranslation(.zero, in: self)
        controller.pan(by: Vec2(delta))
    }

    @objc private func pinch(_ recognizer: UIPinchGestureRecognizer) {
        controller.zoom(by: Double(recognizer.scale), around: Vec2(recognizer.location(in: self)))
        recognizer.scale = 1
    }

    @objc private func rotate(_ recognizer: UIRotationGestureRecognizer) {
        switch recognizer.state {
        case .began:
            turnStart = controller.viewport.rotation
            twist = Twist()
        case .changed:
            // A trackpad reports no touches to measure between.
            let spread: Double = switch recognizer.numberOfTouches {
            case 0: .infinity
            case 1: 0
            default: Vec2(recognizer.location(ofTouch: 0, in: self))
                    .distance(to: Vec2(recognizer.location(ofTouch: 1, in: self)))
            }
            guard let turned = twist.turn(to: Double(recognizer.rotation), spread: spread) else { return }
            let angle = Viewport.snapped(turnStart + turned)
            let location = recognizer.location(in: self)
            let square = angle.remainder(dividingBy: .pi / 2) == 0
            if square, controller.viewport.rotation.remainder(dividingBy: .pi / 2) != 0 {
                alignment.alignmentOccurred(at: location)
            }
            controller.rotate(to: angle, around: Vec2(location))
        default:
            break
        }
    }

    // MARK: Pencil

    public func pencilInteraction(_ interaction: UIPencilInteraction, didReceiveTap tap: UIPencilInteraction.Tap) {
        onPencilAction?()
    }

    public func pencilInteraction(_ interaction: UIPencilInteraction,
                                  didReceiveSqueeze squeeze: UIPencilInteraction.Squeeze) {
        if squeeze.phase == .ended { onPencilAction?() }
    }
}

/// A see-through text view laid over the drawn text: the canvas shows the
/// glyphs, this supplies the caret, selection and keyboard.
private final class CanvasTextView: UITextView {
    let element: ElementID
    var onEscape: (() -> Void)?
    private var shown: TextFieldPlacement?

    init(element: ElementID) {
        self.element = element
        super.init(frame: .zero, textContainer: nil)
        textContainerInset = .zero
        textContainer.lineFragmentPadding = 0
        isScrollEnabled = false
        clipsToBounds = false
        backgroundColor = .clear
        smartQuotesType = .no
        smartDashesType = .no
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used from storyboards") }

    func show(_ placement: TextFieldPlacement) {
        let restyle = shown.map {
            $0.fontName != placement.fontName || $0.fontSize != placement.fontSize || $0.alignment != placement.alignment
                || $0.lineHeight != placement.lineHeight
        } ?? true
        shown = placement
        if text != placement.text { text = placement.text }
        if restyle {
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
                .font: placement.font as UIFont, .paragraphStyle: paragraph,
                // The drawing beneath is what is read.
                .foregroundColor: placement.floating ? UIColor.label : UIColor.clear,
            ]
            let selection = selectedRange
            textStorage.setAttributes(attributes, range: NSRange(location: 0, length: textStorage.length))
            typingAttributes = attributes
            selectedRange = selection
            if placement.floating {
                backgroundColor = .systemBackground
                layer.cornerRadius = placement.size.height / 2
                textContainerInset = UIEdgeInsets(top: 9, left: 16, bottom: 9, right: 16)
                layer.shadowColor = UIColor.black.cgColor
                layer.shadowOpacity = 0.14
                layer.shadowRadius = 12
                layer.shadowOffset = CGSize(width: 0, height: 3)
            }
        }
        transform = .identity
        layer.anchorPoint = .zero
        bounds = CGRect(x: 0, y: 0, width: placement.size.width, height: placement.size.height)
        let t = placement.transform
        center = CGPoint(x: t.tx, y: t.ty)
        transform = CGAffineTransform(a: t.a, b: t.b, c: t.c, d: t.d, tx: 0, ty: 0)
    }

    override var keyCommands: [UIKeyCommand]? {
        [UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [], action: #selector(escape))]
    }

    @objc private func escape() {
        onEscape?()
    }
}
#endif
