import SwiftUI

extension View {
    /// Glass in the light or dark of the app. Left to itself glass takes after what lies under it,
    /// so that over a white page some bars turned light in the dark, and while in use.
    func themedGlass(cornerRadius: CGFloat? = nil) -> some View {
        modifier(ThemedGlass(cornerRadius: cornerRadius))
    }
}

/// Glass that comes and goes with everything on it, in place of `themedGlass` on a view that
/// is added and removed.
///
/// UIKit's glass does not draw while it is see-through: faded like any view, what is on it
/// showed over the bare page and the glass popped in at the end. So its contents fade while
/// the glass itself forms and dissolves. The glass is added here, as SwiftUI no longer
/// updates what is inside a view it is taking away.
struct GlassFade: Transition {
    var cornerRadius: CGFloat?

    static let properties = TransitionProperties(hasMotion: false)

    func body(content: Content, phase: TransitionPhase) -> some View {
        #if os(iOS)
        content
            .opacity(phase.isIdentity ? 1 : 0)
            // Glass dissolves sooner than a view fades, and must not leave first.
            .transaction { if phase == .didDisappear { $0.animation = .easeOut(duration: 0.1) } }
            .modifier(ThemedGlass(cornerRadius: cornerRadius, isShown: phase.isIdentity))
        #else
        // AppKit's glass fades as it should.
        content
            .modifier(ThemedGlass(cornerRadius: cornerRadius))
            .opacity(phase.isIdentity ? 1 : 0)
        #endif
    }
}

private struct ThemedGlass: ViewModifier {
    /// Nil rounds the ends off fully.
    let cornerRadius: CGFloat?
    @Environment(\.colorScheme) private var colorScheme
    /// UIKit only: whether the glass is there, or forming or dissolving on the way.
    var isShown = true

    func body(content: Content) -> some View {
        #if os(iOS)
        content.background {
            GlassBacking(style: colorScheme == .dark ? .dark : .light, cornerRadius: cornerRadius, isShown: isShown)
        }
        #else
        content
            .background {
                GeometryReader { space in
                    GlassBacking(isDark: colorScheme == .dark, cornerRadius: cornerRadius ?? space.size.height / 2)
                        .shadow(color: .black.opacity(colorScheme == .dark ? 0.3 : 0.1), radius: 10, y: 3)
                }
            }
            // What is between the buttons belongs to the bar, not to the page under it.
            .contentShape(cornerRadius.map { AnyShape(.rect(cornerRadius: $0)) } ?? AnyShape(.capsule))
            .onTapGesture {}
        #endif
    }
}

#if os(macOS)
/// The same for AppKit.
private struct GlassBacking: NSViewRepresentable {
    let isDark: Bool
    let cornerRadius: CGFloat

    func makeNSView(context: Context) -> NSGlassEffectView { NSGlassEffectView() }

    func updateNSView(_ view: NSGlassEffectView, context: Context) {
        view.appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
        view.cornerRadius = cornerRadius
        view.tintColor = isDark ? NSColor(white: 0.11, alpha: 0.72) : NSColor(white: 1, alpha: 0.4)
    }
}
#endif

#if os(iOS)

/// SwiftUI has no way to hold glass to one style, while UIKit does. The tint keeps dark glass from
/// turning a pale grey over a white page, on which white icons are hard to see.
private struct GlassBacking: UIViewRepresentable {
    let style: UIUserInterfaceStyle
    let cornerRadius: CGFloat?
    let isShown: Bool

    func makeUIView(context: Context) -> UIVisualEffectView {
        let view = UIVisualEffectView()
        view.overrideUserInterfaceStyle = style
        view.cornerConfiguration = cornerRadius.map { .corners(radius: .fixed($0)) } ?? .capsule()
        view.effect = isShown ? glass : nil
        return view
    }

    func updateUIView(_ view: UIVisualEffectView, context: Context) {
        let restyled = view.overrideUserInterfaceStyle != style
        view.overrideUserInterfaceStyle = style
        // Glass that is already there does not always follow a new style.
        guard restyled || (view.effect != nil) != isShown else { return }
        // Setting the effect inside an animation is how UIKit fades glass, here in step with SwiftUI.
        context.animate { view.effect = isShown ? glass : nil }
    }

    private var glass: UIGlassEffect {
        let glass = UIGlassEffect(style: .regular)
        glass.tintColor = style == .dark ? UIColor(white: 0.11, alpha: 0.72) : UIColor(white: 1, alpha: 0.4)
        return glass
    }
}
#endif

/// The name of what is under the pointer, and what it is for.
struct Tip: Sendable {
    let name: LocalizedStringResource
    let use: LocalizedStringResource
    var shortcut: KeyboardShortcut?

    init(_ name: LocalizedStringResource, _ use: LocalizedStringResource, shortcut: KeyboardShortcut? = nil) {
        self.name = name
        self.use = use
        self.shortcut = shortcut
    }

    /// For the places that take only the system's own tooltips.
    var help: String { "\(String(localized: name))\n\(String(localized: use))" }
}

extension EnvironmentValues {
    /// Which side of a control its tooltip comes out on. A bar says it once for all it holds.
    @Entry var tooltipEdge = Edge.bottom
    /// Set while something lies over the controls, whose tooltips would show through it.
    @Entry var tooltipsHidden = false
}

extension View {
    /// Shows the tip after the pointer has rested here. Without a pointer it is read out as a hint.
    func tooltip(_ tip: Tip?) -> some View {
        modifier(Tooltip(tip: tip))
    }
}

private struct Tooltip: ViewModifier {
    let tip: Tip?
    #if os(macOS)
    @Environment(\.tooltipEdge) private var edge
    @Environment(\.tooltipsHidden) private var hidden
    #endif

    func body(content: Content) -> some View {
        let hint = tip.map { Text($0.use) } ?? Text(verbatim: "")
        #if os(macOS)
        content
            .accessibilityHint(hint)
            .background {
                if let tip, !hidden { TooltipAnchor(tip: tip, edge: edge) }
            }
        #else
        content.accessibilityHint(hint)
        #endif
    }
}

#if os(macOS)
/// Watches for the pointer over a control, without ever taking a click from it.
private struct TooltipAnchor: NSViewRepresentable {
    let tip: Tip
    let edge: Edge

    func makeNSView(context: Context) -> TooltipAnchorView { TooltipAnchorView() }

    func updateNSView(_ view: TooltipAnchorView, context: Context) {
        view.tip = tip
        view.edge = edge
        TooltipPresenter.shared.update(view)
    }

    static func dismantleNSView(_ view: TooltipAnchorView, coordinator: ()) {
        TooltipPresenter.shared.exit(view)
    }
}

private final class TooltipAnchorView: NSView {
    var tip: Tip?
    var edge = Edge.bottom

    override init(frame: NSRect) {
        super.init(frame: frame)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect],
                                       owner: self))
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func mouseEntered(with event: NSEvent) { TooltipPresenter.shared.enter(self) }
    override func mouseExited(with event: NSEvent) { TooltipPresenter.shared.exit(self) }

    override func viewWillMove(toWindow window: NSWindow?) {
        super.viewWillMove(toWindow: window)
        if window == nil { TooltipPresenter.shared.exit(self) }
    }
}

/// The one tooltip on screen. It waits before it first appears, and then moves from control
/// to control without waiting, as long as the pointer goes on looking.
@MainActor
private final class TooltipPresenter {
    static let shared = TooltipPresenter()

    private static let delay = Duration.milliseconds(550), quickDelay = Duration.milliseconds(70)
    private static let width = 250.0, gap = 8.0

    private weak var anchor: TooltipAnchorView?
    private var pending: Task<Void, Never>?
    private var panel: NSPanel?
    private var hiddenAt: ContinuousClock.Instant?
    private var monitor: Any?
    private var observer: (any NSObjectProtocol)?

    private var isShowing: Bool { panel?.isVisible == true }

    func enter(_ view: TooltipAnchorView) {
        let recent = isShowing || hiddenAt.map { ContinuousClock.now - $0 < .milliseconds(350) } ?? false
        dismiss()
        anchor = view
        watch()
        pending = Task { [weak self] in
            try? await Task.sleep(for: recent ? Self.quickDelay : Self.delay)
            guard !Task.isCancelled else { return }
            self?.show()
        }
    }

    func exit(_ view: TooltipAnchorView) {
        if anchor === view { dismiss() }
    }

    /// The control has changed under the pointer, as a switch does when clicked.
    func update(_ view: TooltipAnchorView) {
        if anchor === view, isShowing { show() }
    }

    private func dismiss() {
        pending?.cancel()
        pending = nil
        anchor = nil
        if let panel, panel.isVisible {
            hiddenAt = .now
            panel.orderOut(nil)
        }
        if let monitor { NSEvent.removeMonitor(monitor) }
        if let observer { NotificationCenter.default.removeObserver(observer) }
        monitor = nil
        observer = nil
    }

    /// Anything done elsewhere means the reading is over.
    private func watch() {
        monitor = NSEvent.addLocalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel, .keyDown, .magnify]) { event in
            MainActor.assumeIsolated { TooltipPresenter.shared.dismiss() }
            return event
        }
        observer = NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification,
                                                          object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { TooltipPresenter.shared.dismiss() }
        }
    }

    private func show() {
        guard let anchor, let tip = anchor.tip, let window = anchor.window, window.isVisible,
              window.attachedSheet == nil, !anchor.visibleRect.isEmpty else { return }
        let panel = panel ?? makePanel()
        self.panel = panel
        let isDark = anchor.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        panel.appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)

        let card = NSHostingController(rootView: TooltipCard(tip: tip))
        let size = card.sizeThatFits(in: CGSize(width: Self.width, height: 600))
        let glass = NSGlassEffectView()
        glass.cornerRadius = 11
        glass.tintColor = isDark ? NSColor(white: 0.11, alpha: 0.72) : NSColor(white: 1, alpha: 0.55)
        card.view.frame = CGRect(origin: .zero, size: size)
        glass.contentView = card.view
        panel.contentView = glass

        let target = window.convertToScreen(anchor.convert(anchor.bounds, to: nil))
        let screen = (window.screen ?? NSScreen.main)?.visibleFrame ?? target.insetBy(dx: -600, dy: -600)
        panel.setFrame(CGRect(origin: origin(of: size, beside: target, on: anchor.edge, within: screen), size: size),
                       display: true)
        if !panel.isVisible {
            panel.alphaValue = 0
            panel.orderFront(nil)
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.12
                panel.animator().alphaValue = 1
            }
        }
        panel.invalidateShadow()
    }

    /// Centred on the side asked for, or across from it where the screen ends.
    private func origin(of size: CGSize, beside target: CGRect, on edge: Edge, within screen: CGRect) -> CGPoint {
        let below = target.minY - Self.gap - size.height, above = target.maxY + Self.gap
        let left = target.minX - Self.gap - size.width, right = target.maxX + Self.gap
        var point = CGPoint(x: target.midX - size.width / 2, y: target.midY - size.height / 2)
        switch edge {
        case .bottom: point.y = below >= screen.minY ? below : above
        case .top: point.y = above + size.height <= screen.maxY ? above : below
        case .leading: point.x = left >= screen.minX ? left : right
        case .trailing: point.x = right + size.width <= screen.maxX ? right : left
        }
        point.x = min(max(point.x, screen.minX + 4), screen.maxX - size.width - 4)
        point.y = min(max(point.y, screen.minY + 4), screen.maxY - size.height - 4)
        return CGPoint(x: point.x.rounded(), y: point.y.rounded())
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered,
                            defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .popUpMenu
        panel.ignoresMouseEvents = true
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.collectionBehavior = [.transient, .ignoresCycle, .fullScreenAuxiliary]
        // Said to VoiceOver by the control itself.
        panel.setAccessibilityElement(false)
        return panel
    }
}

private struct TooltipCard: View {
    let tip: Tip

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(tip.name).font(.system(size: 12, weight: .semibold))
                if let shortcut = tip.shortcut {
                    Text(verbatim: shortcut.text)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                }
            }
            Text(tip.use)
                .font(.system(size: 11.5))
                // The secondary grey is too faint to read on dark glass.
                .foregroundStyle(.primary.opacity(0.72))
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 11)
        .padding(.vertical, 8)
    }
}
#endif
