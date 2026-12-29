import SwiftUI

extension View {
    /// Glass in the light or dark of the app. Left to itself glass takes after what lies under it,
    /// so that over a white page some bars turned light in the dark, and while in use.
    func themedGlass(cornerRadius: CGFloat? = nil) -> some View {
        #if os(iOS)
        modifier(ThemedGlass(cornerRadius: cornerRadius))
        #else
        glassEffect(in: cornerRadius.map { AnyShape(.rect(cornerRadius: $0)) } ?? AnyShape(.capsule))
        #endif
    }
}

#if os(iOS)
private struct ThemedGlass: ViewModifier {
    /// Nil rounds the ends off fully.
    let cornerRadius: CGFloat?
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content.background { GlassBacking(style: colorScheme == .dark ? .dark : .light, cornerRadius: cornerRadius) }
    }
}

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
