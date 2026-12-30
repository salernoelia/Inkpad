import SwiftUI

/// A labelled slider with a typed value. A drag is one undo step.
struct ValueSlider: View {
    let title: LocalizedStringKey
    var tip: Tip?
    let value: Double
    let range: ClosedRange<Double>
    var format: FloatingPointFormatStyle<Double> = .number.precision(.fractionLength(0...1))
    /// Spreads small values over more of the track.
    var exponent = 1.0
    var onEditing: (Bool) -> Void = { _ in }
    let onChange: (Double) -> Void
    @State private var scrubStart: Double?

    /// Dragging the label sideways adjusts the value finely.
    private var scrub: some Gesture {
        DragGesture(minimumDistance: 4)
            .onChanged { drag in
                if scrubStart == nil {
                    scrubStart = value
                    onEditing(true)
                }
                let step = (range.upperBound - range.lowerBound) / 600
                onChange(min(range.upperBound, max(range.lowerBound, (scrubStart ?? value) + drag.translation.width * step)))
            }
            .onEnded { _ in
                scrubStart = nil
                onEditing(false)
            }
    }

    private var position: Binding<Double> {
        let span = range.upperBound - range.lowerBound
        return Binding(
            get: { pow(min(1, max(0, (value - range.lowerBound) / span)), 1 / exponent) },
            set: { onChange(range.lowerBound + pow($0, exponent) * span) })
    }

    #if os(macOS)
    @FocusState private var typing: Bool

    /// One line, with the titles of a panel's sliders as wide as each other.
    var body: some View {
        HStack(spacing: 8) {
            label.frame(width: 72, alignment: .leading)
            slider.controlSize(.small)
            TextField(title, value: number, format: format)
                .labelsHidden()
                .focused($typing)
                .numberField(focused: typing)
                .frame(width: 46)
        }
        .tooltip(tip)
    }
    #else
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                label
                Spacer()
                TextField(title, value: number, format: format)
                    .multilineTextAlignment(.center)
                    .textFieldStyle(.plain)
                    .font(.subheadline.monospacedDigit())
                    .labelsHidden()
                    .frame(width: 60, height: 28)
                    .background(.fill.tertiary, in: Capsule())
                    .keyboardType(.numbersAndPunctuation)
            }
            slider
        }
    }
    #endif

    private var number: Binding<Double> {
        Binding(get: { value }, set: { onChange(min(range.upperBound, max(range.lowerBound, $0))) })
    }

    private var label: some View {
        Text(title)
            .font(Panel.label)
            .lineLimit(1)
            .contentShape(Rectangle())
            .gesture(scrub)
    }

    private var slider: some View {
        Slider(value: position, in: 0...1, onEditingChanged: onEditing)
            .accessibilityLabel(Text(title))
            .accessibilityValue(Text(value, format: format))
    }
}

/// A dial for a direction, such as the angle of a shadow.
struct AngleDial: View {
    let angle: Double
    var onEditing: (Bool) -> Void = { _ in }
    let onChange: (Double) -> Void
    @State private var dragging = false

    var body: some View {
        Circle()
            .fill(.quaternary)
            .overlay {
                GeometryReader { geometry in
                    let radius = geometry.size.width / 2
                    Path { path in
                        path.move(to: CGPoint(x: radius, y: radius))
                        path.addLine(to: CGPoint(x: radius + cos(angle) * (radius - 4), y: radius + sin(angle) * (radius - 4)))
                    }
                    .stroke(.tint, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                }
            }
            .frame(width: 44, height: 44)
            .contentShape(Circle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { drag in
                    if !dragging {
                        dragging = true
                        onEditing(true)
                    }
                    onChange(atan2(drag.location.y - 22, drag.location.x - 22))
                }
                .onEnded { _ in
                    dragging = false
                    onEditing(false)
                })
            .accessibilityLabel("Angle")
            .accessibilityValue(Text("\(Int(angle * 180 / .pi)) degrees"))
            .accessibilityAdjustableAction { direction in
                onChange(angle + (direction == .increment ? 1 : -1) * .pi / 12)
            }
    }
}
