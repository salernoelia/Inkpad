import InkEditing
import InkModel
import SwiftUI

/// How the tiles along a line take on its form.
struct BrushShape: View {
    let model: EditorModel
    let brush: PathBrush

    var body: some View {
        SegmentedCapsule(selection: brush.bends, options: [
            (true, "Bend tiles", "point.topleft.down.to.point.bottomright.curvepath", .bendTiles),
            (false, "Keep shape", "square.on.square", .keepShape),
        ]) { bends in
            model.editor.setBrush { $0.bends = bends }
        }
        if !brush.bends {
            BrushSwitch(model: model, brush: brush, title: "Turn with path", symbol: "arrow.triangle.turn.up.right.diamond",
                        tip: .turnWithPath, path: \.turns)
        }
        BrushSwitch(model: model, brush: brush, title: "Fit between corners", symbol: "square.dashed", tip: .fitCorners,
                    path: \.stopsAtCorners)
        BrushSwitch(model: model, brush: brush, title: "Other side up", symbol: "arrow.up.and.down.righttriangle.up.righttriangle.down",
                    tip: .otherSideUp, path: \.flips)
    }
}

/// Where the tiles sit along a line, and whether all of them are there.
struct BrushPlacing: View {
    let model: EditorModel
    let brush: PathBrush

    var body: some View {
        ValueChip(model: model, title: "Spacing", symbol: "arrow.left.and.right", tip: .brushSpacing, value: brush.spacing * 100,
                  range: -90...300, unit: "%", interaction: "Change Stroke") { value in
            model.editor.setBrush { $0.spacing = value / 100 }
        }
        ValueChip(model: model, title: "Offset", symbol: "arrow.right.to.line", tip: .brushOffset, value: brush.offset * 100,
                  range: 0...99, unit: "%", interaction: "Change Stroke") { value in
            model.editor.setBrush { $0.offset = value / 100 }
        }
        let shown = model.observe { $0.brushCount?.shown } ?? 0
        let total = model.observe { $0.brushCount?.total } ?? 0
        if shown < total {
            Label("\(shown) of \(total)", systemImage: "exclamationmark.triangle")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize()
                .accessibilityLabel("Showing \(shown) of \(total) tiles")
        }
    }
}

private struct BrushSwitch: View {
    let model: EditorModel
    let brush: PathBrush
    let title: LocalizedStringKey
    let symbol: String
    let tip: Tip
    let path: WritableKeyPath<PathBrush, Bool> & Sendable

    var body: some View {
        let on = brush[keyPath: path]
        Button(title, systemImage: symbol) { model.editor.setBrush { $0[keyPath: path].toggle() } }
            .buttonStyle(BarButtonStyle(on ? .on : .plain))
            .accessibilityAddTraits(on ? .isSelected : [])
            .tooltip(tip)
    }
}
