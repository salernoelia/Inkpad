import InkEditing
import InkGeometry
import InkModel
import SwiftUI

extension ToolKind {
    var hasOptions: Bool {
        switch self {
        case .rectangle, .polygon, .star, .spiral, .eraser, .freehand, .closedFreehand: true
        default: false
        }
    }
}

extension EditorModel {
    var showsToolOptions: Bool {
        tool.hasOptions || observe { $0.tileEdit != nil || $0.replicaSession != nil || $0.keyTile != nil }
    }

    /// Keeps or throws away the mirror being set up and leaves its tool.
    func closeReplicaSession(apply: Bool) {
        let guide = observe { $0.replicaSession?.isGuide == true }
        if apply {
            editor.finishReplicaSession(apply: true)
        } else {
            editor.cancelReplicaSession()
        }
        // A guide is there to be drawn in.
        tool = guide && apply ? .freehand : .select
    }
}

/// Stays on screen while everything drawn is being mirrored.
struct GuidePill: View {
    let model: EditorModel

    var body: some View {
        if let guide = model.observe({ $0.replicaSession == nil ? $0.guide : nil }) {
            CanvasPill(symbol: "flip.horizontal", dismiss: "Stop mirroring") {
                model.editor.exitGuide()
            } content: {
                Text(verbatim: "×\(guide.replicator.transforms.count)").monospacedDigit()
            }
        }
    }
}

/// Says what the next tap does while a text box is waiting for its path.
struct PathPickPill: View {
    let model: EditorModel

    var body: some View {
        if model.observe({ $0.textAwaitingPath != nil }) {
            CanvasPill(symbol: "hand.tap", dismiss: "Cancel") {
                model.editor.requestTextOnPath()
            } content: {
                Text("Tap a path")
            }
        }
    }
}

/// A short note about a mode that is on, with the way out of it.
private struct CanvasPill<Content: View>: View {
    let symbol: String
    let dismiss: LocalizedStringKey
    let action: () -> Void
    @ViewBuilder let content: Content

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).foregroundStyle(Color.accentColor)
            content
            Button(dismiss, systemImage: "xmark", action: action)
                .buttonStyle(BarButtonStyle(.quiet, size: 28))
        }
        .font(.subheadline.weight(.semibold))
        .padding(.leading, 14)
        .padding(6)
        .glassEffect()
    }
}

/// Settings of the current tool, next to the canvas rather than in a panel.
struct ToolOptionsBar: View {
    let model: EditorModel

    var body: some View {
        if model.observe({ $0.tileEdit != nil }) {
            HStack(spacing: 10) {
                Text("Editing tile").font(.subheadline.weight(.semibold)).padding(.leading, 10)
                Button("Done", systemImage: "checkmark") { model.editor.finishTileEdit() }
                    .buttonStyle(BarButtonStyle(.confirm))
            }
        } else if let session = model.observe({ $0.replicaSession }) {
            fitted { ReplicaOptions(model: model, session: session) }
        } else if let key = model.observe({ $0.keyTile }) {
            fitted { PatternOptions(model: model, fill: key.fill) }
        } else {
            toolSettings
        }
    }

    /// Scrolls where the window is too narrow for every control.
    private func fitted(@ViewBuilder _ content: () -> some View) -> some View {
        let row = HStack(spacing: 8) { content() }
        return ViewThatFits(in: .horizontal) {
            row
            ScrollView(.horizontal) { row }.scrollIndicators(.hidden)
        }
    }

    private var toolSettings: some View {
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
        .padding(.horizontal, 8)
        .padding(.vertical, 2)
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

private struct ReplicaOptions: View {
    let model: EditorModel
    let session: ReplicaSession

    private var replicator: Replicator { session.replicator }

    var body: some View {
        switch replicator.layout {
        case .symmetry(let origin, let angle, let order, let reflect):
            SegmentedCapsule(selection: replicator.mirrorMode ?? .mirror, options: [
                (.mirror, "Mirror", "flip.horizontal"),
                (.rotate, "Rotate", "arrow.triangle.2.circlepath"),
                (.kaleidoscope, "Kaleidoscope", "snowflake"),
            ]) { model.editor.setMirrorMode($0) }
            let range = switch replicator.mirrorMode {
            case .mirror: 1...2
            case .rotate: 2...Replicator.maximumOrder
            default: 3...Replicator.maximumOrder
            }
            CountControl(title: "Copies", label: "×\(replicator.transforms.count)", value: order, range: range) {
                set(.symmetry(origin: origin, angle: angle, order: $0, reflect: reflect))
            }
            if reflect && order <= 2 {
                toggle("Join halves", "arrow.right.and.line.vertical.and.arrow.left", isOn: replicator.join) {
                    var next = replicator
                    next.join.toggle()
                    model.editor.setReplicator(next)
                }
            }
        case .grid(let columns, let rows, let step, let stagger):
            repeatMode
            CountControl(title: "Columns", symbol: "arrow.left.and.right", label: "\(columns)", value: columns,
                         range: 1...Replicator.maximumSide) {
                set(.grid(columns: $0, rows: rows, step: step, stagger: stagger))
            }
            CountControl(title: "Rows", symbol: "arrow.up.and.down", label: "\(rows)", value: rows,
                         range: 1...Replicator.maximumSide) {
                set(.grid(columns: columns, rows: $0, step: step, stagger: stagger))
            }
            toggle("Stagger rows", "rectangle.grid.3x2", isOn: stagger != 0) {
                set(.grid(columns: columns, rows: rows, step: step, stagger: stagger == 0 ? 0.5 : 0))
            }
        case .radial(let center, let count, let sweep):
            repeatMode
            CountControl(title: "Copies", label: "×\(count)", value: count, range: 2...Replicator.maximumOrder) {
                set(.radial(center: center, count: $0, sweep: sweep))
            }
        }
        if session.existing == nil && !session.sources.isEmpty {
            toggle("Keep copies linked", "link", isOn: session.live) {
                model.editor.setReplicaLive(!session.live)
            }
        }
        HStack(spacing: 8) {
            Button("Cancel", systemImage: "xmark") { model.closeReplicaSession(apply: false) }
                .buttonStyle(BarButtonStyle(.cancel))
            Button("Apply", systemImage: "checkmark") { model.closeReplicaSession(apply: true) }
                .buttonStyle(BarButtonStyle(.confirm))
        }
        .padding(.leading, 6)
    }

    private var repeatMode: some View {
        SegmentedCapsule(selection: replicator.repeatMode ?? .grid, options: [
            (.grid, "Grid", "square.grid.3x3"),
            (.radial, "Radial", "circle.dotted"),
        ]) { model.editor.setRepeatMode($0) }
    }

    private func toggle(_ title: LocalizedStringKey, _ symbol: String, isOn: Bool,
                        action: @escaping () -> Void) -> some View {
        Button(title, systemImage: symbol, action: action)
            .buttonStyle(BarButtonStyle(isOn ? .on : .plain))
            .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func set(_ layout: Replicator.Layout) {
        var next = replicator
        next.layout = layout
        model.editor.setReplicator(next)
    }
}

/// The numeric side of the handles on a pattern's key tile. Values read at a
/// glance; a tap opens the slider for one.
private struct PatternOptions: View {
    let model: EditorModel
    let fill: PatternFill

    private static let layouts: [(value: PatternLayout, title: LocalizedStringKey, symbol: String)] = [
        (.grid, "Grid", "square.grid.2x2"),
        (.brick, "Brick", "rectangle.grid.3x2"),
        (.hex, "Hex", "hexagon"),
        (.mirror, "Mirrored", "flip.horizontal"),
    ]

    var body: some View {
        Menu {
            Picker("Layout", selection: Binding(get: { fill.layout }, set: { layout in
                model.editor.setPattern { $0.layout = layout }
            })) {
                ForEach(Self.layouts, id: \.value) { Label($0.title, systemImage: $0.symbol).tag($0.value) }
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: Self.layouts.first { $0.value == fill.layout }?.symbol ?? "square.grid.2x2")
                Image(systemName: "chevron.up.chevron.down").font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .chip()
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Layout")

        ValueChip(model: model, title: "Size", symbol: "arrow.up.left.and.arrow.down.right",
                  value: model.observe { $0.patternScale * 100 }, range: 10...400, unit: "%") {
            model.editor.setPattern(scale: $0 / 100)
        }
        ValueChip(model: model, title: "Angle", symbol: "angle",
                  value: model.observe { $0.patternAngle * 180 / .pi }, range: -180...180, unit: "°") {
            model.editor.setPattern(angle: $0 * .pi / 180)
        }
        ValueChip(model: model, title: "Spacing", symbol: "arrow.left.and.right",
                  value: fill.gap.x, range: -20...100, unit: "") { gap in
            model.editor.setPattern { $0.gap = Vec2(gap, gap) }
        }

        Button("Scatter", systemImage: "shuffle") {
            model.editor.setPattern { $0.jitter = $0.jitter > 0 ? 0 : 0.5 }
        }
        .buttonStyle(BarButtonStyle(fill.jitter > 0 ? .on : .plain))
        .accessibilityAddTraits(fill.jitter > 0 ? .isSelected : [])
        Button("Edit tile", systemImage: "pencil") { model.editor.editTile() }
            .buttonStyle(BarButtonStyle(.plain))
    }
}

private struct ValueChip: View {
    let model: EditorModel
    let title: LocalizedStringKey
    let symbol: String
    let value: Double
    let range: ClosedRange<Double>
    let unit: String
    let set: (Double) -> Void
    @State private var open = false

    private var text: String { "\(Int(value.rounded()))\(unit)" }

    var body: some View {
        Button {
            open = true
        } label: {
            HStack(spacing: 6) {
                Image(systemName: symbol).foregroundStyle(.secondary)
                Text(verbatim: text).monospacedDigit().lineLimit(1)
            }
            .chip()
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(title))
        .accessibilityValue(Text(verbatim: text))
        .popover(isPresented: $open) {
            VStack(spacing: 10) {
                HStack {
                    Text(title).font(.headline)
                    Spacer()
                    Text(verbatim: text).monospacedDigit().foregroundStyle(.secondary)
                }
                Slider(value: Binding(get: { min(max(value, range.lowerBound), range.upperBound) }, set: set),
                       in: range) { dragging in
                    model.setInteracting(dragging, name: "Change Pattern")
                }
                .accessibilityLabel(Text(title))
            }
            .padding(16)
            .frame(width: 260)
            .presentationCompactAdaptation(.popover)
        }
    }
}

private struct CountControl: View {
    let title: LocalizedStringKey
    var symbol: String?
    let label: String
    let value: Int
    let range: ClosedRange<Int>
    let set: (Int) -> Void

    var body: some View {
        HStack(spacing: 2) {
            if let symbol {
                Image(systemName: symbol).foregroundStyle(.secondary).padding(.leading, 10)
            }
            Button("Fewer", systemImage: "minus") { set(value - 1) }
                .disabled(value <= range.lowerBound)
            Text(verbatim: label).monospacedDigit().frame(minWidth: 30)
            Button("More", systemImage: "plus") { set(value + 1) }
                .disabled(value >= range.upperBound)
        }
        .font(.subheadline.weight(.semibold))
        .buttonStyle(BarButtonStyle(.plain))
        .buttonRepeatBehavior(.enabled)
        .background(.fill.tertiary, in: Capsule())
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(title))
    }
}

/// One of a few, on a track with the chosen one raised.
private struct SegmentedCapsule<Value: Hashable>: View {
    let selection: Value
    let options: [(value: Value, title: LocalizedStringKey, symbol: String)]
    let choose: (Value) -> Void

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options, id: \.value) { option in
                let chosen = option.value == selection
                Button {
                    choose(option.value)
                } label: {
                    Image(systemName: option.symbol)
                        .font(.body.weight(chosen ? .semibold : .regular))
                        .foregroundStyle(chosen ? .primary : .secondary)
                        .frame(width: 44, height: 30)
                        .background {
                            if chosen {
                                Capsule().fill(Color.raised).shadow(color: .black.opacity(0.14), radius: 2, y: 1)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(option.title))
                .accessibilityAddTraits(chosen ? .isSelected : [])
            }
        }
        .padding(3)
        .background(.fill.tertiary, in: Capsule())
        .animation(.snappy(duration: 0.22), value: selection)
    }
}

/// The round buttons of the bars: one shape, told apart by tint alone.
private struct BarButtonStyle: ButtonStyle {
    enum Kind { case plain, on, quiet, cancel, confirm }

    let kind: Kind
    var size = 36.0

    init(_ kind: Kind, size: Double = 36) {
        self.kind = kind
        self.size = size
    }

    func makeBody(configuration: Configuration) -> some View {
        Face(configuration: configuration, kind: kind, size: size)
    }

    private struct Face: View {
        let configuration: Configuration
        let kind: Kind
        let size: Double
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .labelStyle(.iconOnly)
                .font(.system(size: size * 0.42, weight: .semibold))
                .foregroundStyle(glyph)
                .frame(width: size, height: size)
                .background(backing, in: Circle())
                .contentShape(Circle())
                .opacity(isEnabled ? (configuration.isPressed ? 0.55 : 1) : 0.3)
        }

        private var glyph: AnyShapeStyle {
            switch kind {
            case .plain: AnyShapeStyle(.primary)
            case .on: AnyShapeStyle(Color.accentColor)
            case .quiet: AnyShapeStyle(.secondary)
            case .cancel: AnyShapeStyle(Color.red)
            case .confirm: AnyShapeStyle(Color.white)
            }
        }

        private var backing: AnyShapeStyle {
            switch kind {
            case .plain: AnyShapeStyle(.clear)
            case .on: AnyShapeStyle(Color.accentColor.opacity(0.16))
            case .quiet: AnyShapeStyle(.fill.tertiary)
            case .cancel: AnyShapeStyle(Color.red.opacity(0.12))
            case .confirm: AnyShapeStyle(Color.accentColor)
            }
        }
    }
}

private extension View {
    /// A capsule holding a value or a menu.
    func chip() -> some View {
        font(.subheadline.weight(.semibold))
            .padding(.horizontal, 12)
            .frame(height: 36)
            .background(.fill.tertiary, in: Capsule())
            .contentShape(Capsule())
    }
}

private extension Color {
    static var raised: Color {
        #if os(macOS)
        Color(nsColor: .controlColor)
        #else
        Color(uiColor: .systemBackground)
        #endif
    }
}
