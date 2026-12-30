import InkEditing
import InkModel
import SwiftUI

/// Sets out guide lines over the page, which shows them as they will be.
struct GuideLayoutOptions: View {
    let model: EditorModel
    let layout: GuideLayout

    /// Chips show whole numbers, so units too coarse for that give way to finer ones.
    private var unit: DocumentUnit {
        switch model.observe({ $0.drawing.settings.units }) {
        case .centimeters: .millimeters
        case .inches, .picas: .points
        case let unit: unit
        }
    }

    var body: some View {
        let size = model.observe { $0.drawing.size }
        let side = min(size.width, size.height)
        distance("Margins", "inset.filled.rectangle", .guideMargins, \.margin, upTo: side * 0.45)
        CountControl(title: "Columns", symbol: "rectangle.split.3x1", tip: .guideColumns, label: "\(layout.columns)", value: layout.columns,
                     range: GuideLayout.counts) { set(\.columns, $0) }
        CountControl(title: "Rows", symbol: "rectangle.split.1x2", tip: .guideRows, label: "\(layout.rows)", value: layout.rows,
                     range: GuideLayout.counts) { set(\.rows, $0) }
        if layout.columns > 1 || layout.rows > 1 {
            distance("Gutter", "arrow.left.and.right", .guideGutter, \.gutter, upTo: side / 4)
        }
        toggle("Center Lines", "plus.viewfinder", .guideCenterLines, \.centered)
        if model.observe({ $0.canRemoveGuides }) { toggle("Replace Guides", "arrow.triangle.2.circlepath", .guideReplace, \.replaces) }
    }

    private func set<T>(_ path: WritableKeyPath<GuideLayout, T>, _ value: T) {
        var next = layout
        next[keyPath: path] = value
        model.editor.setGuideLayout(next)
    }

    private func distance(_ title: LocalizedStringKey, _ symbol: String, _ tip: Tip, _ path: WritableKeyPath<GuideLayout, Double>,
                          upTo limit: Double) -> some View {
        ValueChip(model: model, title: title, symbol: symbol, tip: tip, value: layout[keyPath: path] / unit.pointsPerUnit,
                  range: 0...max(1, (limit / unit.pointsPerUnit).rounded(.down)), unit: " " + unit.abbreviation,
                  interaction: nil) { set(path, $0.rounded() * unit.pointsPerUnit) }
    }

    private func toggle(_ title: LocalizedStringKey, _ symbol: String, _ tip: Tip, _ path: WritableKeyPath<GuideLayout, Bool>) -> some View {
        let on = layout[keyPath: path]
        return Button(title, systemImage: symbol) { set(path, !on) }
            .buttonStyle(BarButtonStyle(on ? .on : .plain))
            .accessibilityAddTraits(on ? .isSelected : [])
            .tooltip(tip)
    }
}
