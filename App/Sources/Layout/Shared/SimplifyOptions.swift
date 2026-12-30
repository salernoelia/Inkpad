import InkEditing
import SwiftUI

/// How much an outline is simplified, and what that saves.
struct SimplifyOptions: View {
    let model: EditorModel
    let session: SimplifySession

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "scribble.variable").foregroundStyle(.secondary).accessibilityHidden(true)
            Slider(value: Binding(get: { session.amount }, set: { model.editor.setSimplify(amount: $0) }), in: 0...100)
                .frame(minWidth: 120, idealWidth: 180, maxWidth: 220)
                .accessibilityLabel(Text("Amount"))
                .accessibilityValue(Text(spoken))
                .tooltip(.simplifyAmount)
            anchors
        }
        .padding(.leading, 12)
        Button("Keep corners", systemImage: "square.on.circle") {
            model.editor.setSimplify(keepsCorners: !session.keepsCorners)
        }
        .buttonStyle(BarButtonStyle(session.keepsCorners ? .on : .plain))
        .accessibilityAddTraits(session.keepsCorners ? .isSelected : [])
        .tooltip(.keepCorners)
    }

    @ViewBuilder private var anchors: some View {
        if session.isAlreadySimple {
            Text("Already simple").foregroundStyle(.secondary).fixedSize()
        } else {
            HStack(spacing: 4) {
                Text(session.anchorsBefore, format: .number).foregroundStyle(.secondary)
                Image(systemName: "arrow.right").font(.caption2.weight(.semibold)).foregroundStyle(.tertiary)
                Text(session.anchorsAfter, format: .number).fontWeight(.semibold)
                    .contentTransition(.numericText(value: Double(session.anchorsAfter)))
            }
            .monospacedDigit()
            .fixedSize()
            .animation(.snappy(duration: 0.2), value: session.anchorsAfter)
            .accessibilityHidden(true)
        }
    }

    private var spoken: LocalizedStringKey {
        session.isAlreadySimple ? "Already simple" : "\(session.anchorsBefore) anchors become \(session.anchorsAfter)"
    }
}
