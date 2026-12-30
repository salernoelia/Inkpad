import InkCoreGraphics
import InkEditing
import InkGeometry
import InkModel
import SwiftUI

extension WidthPreset {
    var title: LocalizedStringKey {
        switch self {
        case .uniform: "Even"
        case .taperStart: "Thin start"
        case .taperEnd: "Thin end"
        case .taperBoth: "Thin ends"
        case .lens: "Lens"
        case .brush: "Brush stroke"
        }
    }

    var tipName: LocalizedStringResource {
        switch self {
        case .uniform: "Even"
        case .taperStart: "Thin start"
        case .taperEnd: "Thin end"
        case .taperBoth: "Thin ends"
        case .lens: "Lens"
        case .brush: "Brush stroke"
        }
    }
}

/// The ways a line can swell and taper, each drawn as it looks.
struct WidthProfileRow: View {
    let model: EditorModel
    let profile: WidthProfile?

    var body: some View {
        HStack(spacing: 6) {
            ChoiceRow(choices: WidthPreset.allCases.map(\.profile), selection: profile,
                      name: { WidthPreset($0)?.title ?? "Custom" },
                      onPick: { model.apply(.strokeProfile($0)) },
                      tip: { Tip(WidthPreset($0)?.tipName ?? Tip.widthProfile.name, Tip.widthProfile.use) }) {
                WidthSample(profile: $0)
            }
            Button("Turn around", systemImage: "arrow.left.arrow.right") {
                model.apply(.strokeProfile(profile?.reversed))
            }
            .buttonStyle(BarButtonStyle(.plain, size: Bar.control - 2))
            .disabled(profile == nil)
            .opacity(profile == nil ? 0.35 : 1)
            .tooltip(.turnProfile)
        }
    }
}

private struct WidthSample: View {
    let profile: WidthProfile?

    /// All six and the button have to fit across the Mac's slim panel.
    #if os(iOS)
    private static let width = 36.0
    #else
    private static let width = 27.0
    #endif

    var body: some View {
        Path(CGPath.make(VariableStroke(width: 9, profile: profile ?? WidthProfile([.init(0, 0.55)])!, cap: .round)
                .outline(of: .line(from: Vec2(4, 7), to: Vec2(Self.width - 4, 7)))))
            .fill(.primary)
            .frame(width: Self.width, height: 14)
    }
}
