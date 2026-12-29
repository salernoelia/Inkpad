import InkEditing
import SwiftUI

extension ToolKind {
    var hasOptions: Bool {
        switch self {
        case .rectangle, .polygon, .star, .spiral, .eraser, .freehand, .closedFreehand: true
        default: false
        }
    }
}

/// Settings of the current tool, next to the canvas rather than in a panel.
struct ToolOptionsBar: View {
    let model: EditorModel

    var body: some View {
        HStack(spacing: 16) {
            switch model.tool {
            case .rectangle:
                slider("Corner Radius", \.cornerRadius, 0...100)
            case .polygon:
                stepper("Sides", \.polygonSides, 3...20)
            case .star:
                stepper("Points", \.starPoints, 3...50)
                slider("Inner Radius", \.starInnerRatio, 0.05...2, fraction: 2)
            case .spiral:
                slider("Decay", \.spiralDecay, 10...99)
            case .eraser:
                slider("Size", \.eraserSize, 2...100)
            case .freehand, .closedFreehand:
                slider("Smoothing", \.smoothing, 0.5...20)
            default:
                EmptyView()
            }
        }
    }

    private func slider(_ title: LocalizedStringKey, _ path: WritableKeyPath<ToolOptions, Double>,
                        _ range: ClosedRange<Double>, fraction: Int = 0) -> some View {
        HStack(spacing: 8) {
            Text(title)
            Slider(value: Binding(get: { model.options[keyPath: path] }, set: { model.options[keyPath: path] = $0 }),
                   in: range) { dragging in
                // One drag reshaping the last shape is one step to undo.
                model.setInteracting(dragging, name: "Adjust Shape")
            }
                .frame(width: 160)
                .accessibilityLabel(Text(title))
            Text(model.options[keyPath: path], format: .number.precision(.fractionLength(fraction)))
                .monospacedDigit()
                .frame(width: 40, alignment: .trailing)
        }
    }

    private func stepper(_ title: LocalizedStringKey, _ path: WritableKeyPath<ToolOptions, Int>,
                         _ range: ClosedRange<Int>) -> some View {
        Stepper(value: Binding(get: { model.options[keyPath: path] }, set: { model.options[keyPath: path] = $0 }),
                in: range) {
            HStack {
                Text(title)
                Text(model.options[keyPath: path], format: .number).monospacedDigit()
            }
        }
        .fixedSize()
    }
}
