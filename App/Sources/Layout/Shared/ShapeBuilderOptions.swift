import InkEditing
import SwiftUI

/// Whether a drag over the areas of overlapping shapes joins them or takes them away.
struct ShapeBuilderOptions: View {
    let model: EditorModel
    let session: ShapeBuilderSession?

    var body: some View {
        if let session {
            SegmentedCapsule(selection: session.removes, options: [
                (false, "Join areas", "plus"),
                (true, "Remove areas", "minus"),
            ]) { model.editor.setBuilderRemoves($0) }
            Button("Join all", systemImage: "square.on.square") { model.editor.joinAllAreas() }
                .buttonStyle(BarButtonStyle(.plain))
            Text(session.areaCount == 1 ? "1 area" : "\(session.areaCount) areas")
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .fixedSize()
        } else {
            Text("Select overlapping shapes")
                .foregroundStyle(.secondary)
                .fixedSize()
                .padding(.leading, 12)
        }
    }
}
