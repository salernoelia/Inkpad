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
