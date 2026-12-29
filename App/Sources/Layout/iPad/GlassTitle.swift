#if os(iOS)
import SwiftUI

/// The drawing's name on glass like the buttons in the bar, so that it can be read over
/// artwork. A tap brings up the system's menu, which renames the file. The system's arrow for
/// that ends up under the glass, so another one stands in for it.
struct GlassTitle: View {
    let name: String
    let maximumWidth: CGFloat

    /// How far the arrow reaches past the name.
    private static let arrow = 34.0

    var body: some View {
        Text(verbatim: name)
            .font(.headline)
            .lineLimit(1)
            .truncationMode(.middle)
            .frame(maxWidth: maximumWidth)
            .fixedSize(horizontal: true, vertical: false)
            .padding(.leading, 18)
            .frame(height: 44)
            .background {
                Color.clear
                    .glassEffect(.regular, in: Capsule())
                    .overlay(alignment: .trailing) {
                        Image(systemName: "chevron.down")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.secondary)
                            .padding(.trailing, 16)
                            .accessibilityHidden(true)
                    }
                    .padding(.trailing, -Self.arrow)
            }
    }
}
#endif
