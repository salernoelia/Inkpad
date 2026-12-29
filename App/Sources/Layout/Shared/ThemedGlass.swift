import SwiftUI

extension View {
    /// Glass in the light or dark of the app. Left to itself glass takes after what lies under it,
    /// so that over a white page some bars turned light in the dark, and while in use.
    func themedGlass(cornerRadius: CGFloat? = nil) -> some View {
        modifier(ThemedGlass(cornerRadius: cornerRadius))
    }
}

private struct ThemedGlass: ViewModifier {
    /// Nil rounds the ends off fully.
    let cornerRadius: CGFloat?
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        #if os(iOS)
        content.background { GlassBacking(style: colorScheme == .dark ? .dark : .light, cornerRadius: cornerRadius) }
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

    func makeUIView(context: Context) -> UIVisualEffectView {
        let view = UIVisualEffectView()
        view.overrideUserInterfaceStyle = style
        view.cornerConfiguration = cornerRadius.map { .corners(radius: .fixed($0)) } ?? .capsule()
        view.effect = glass
        return view
    }

    func updateUIView(_ view: UIVisualEffectView, context: Context) {
        guard view.overrideUserInterfaceStyle != style else { return }
        view.overrideUserInterfaceStyle = style
        // Glass that is already there does not always follow.
        view.effect = glass
    }

    private var glass: UIGlassEffect {
        let glass = UIGlassEffect(style: .regular)
        glass.tintColor = style == .dark ? UIColor(white: 0.11, alpha: 0.72) : UIColor(white: 1, alpha: 0.4)
        return glass
    }
}
#endif
