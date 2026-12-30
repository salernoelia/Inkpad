import InkEditing
import InkGeometry
import InkModel
import SwiftUI

extension EditorModel {
    var showsToolOptions: Bool {
        !tool.settings.isEmpty || observe { $0.replicaSession != nil || $0.keyTile != nil || $0.showsBrushOptions
            || $0.effectSession != nil || $0.sourceEdit != nil || $0.simplifySession != nil || $0.traceSession != nil
            || $0.tool == .shapeBuilder || $0.guideLayout != nil }
    }

    /// Applies or throws away the mirror being set up and leaves its tool.
    func closeReplicaSession(apply: Bool) {
        let guide = observe { $0.replicaSession?.isGuide == true }
        if apply {
            editor.finishReplicaSession(apply: true)
        } else {
            editor.cancelReplicaSession()
        }
        // A guide that is still on is there to be drawn in.
        tool = guide && observe({ $0.guide != nil }) ? .freehand : .select
    }
}

/// Names the pattern being edited, with the way back to the drawing.
struct TilePill: View {
    let model: EditorModel

    var body: some View {
        if let tile = model.observe({ $0.tileEdit }) {
            HStack(spacing: 10) {
                Text(verbatim: tile.name).lineLimit(1)
                    .frame(maxWidth: 160)
                    .fixedSize(horizontal: true, vertical: false)
                    .accessibilityLabel(Text("Editing tile"))
                    .accessibilityValue(Text(verbatim: tile.name))
                Button("Done", systemImage: "checkmark") { model.editor.finishTileEdit() }
                    .buttonStyle(BarButtonStyle(.confirm))
                    .tooltip(.done)
            }
            .font(.subheadline.weight(.semibold))
            .padding(.leading, 16)
            .padding(4)
            .themedGlass()
        }
    }
}

/// Says what is being worked in, with the ways out: one group at a time, or all of them at once.
struct FocusPill: View {
    let model: EditorModel

    var body: some View {
        let path = model.observe { $0.focusPath }
        if let group = path.last {
            HStack(spacing: 6) {
                if path.count > 1 {
                    Button("Back", systemImage: "chevron.left") { model.editor.leaveFocus() }
                        .buttonStyle(BarButtonStyle(.plain))
                        .tooltip(.leaveGroup)
                }
                Label {
                    Text(title(group)).lineLimit(1)
                } icon: {
                    Image(systemName: "viewfinder").foregroundStyle(Color.accentColor)
                }
                .padding(.leading, path.count > 1 ? 0 : 10)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text("Editing parts"))
                .accessibilityValue(Text(title(group)))
                Button("Done", systemImage: "checkmark") { model.editor.leaveFocus(completely: true) }
                    .buttonStyle(BarButtonStyle(.confirm))
                    .tooltip(.done)
                    .padding(.leading, 4)
            }
            .font(.subheadline.weight(.semibold))
            .fixedSize()
            .padding(4)
            .themedGlass()
        }
    }

    private func title(_ group: Element) -> LocalizedStringResource {
        guard let replicator = group.replicator else { return "Group" }
        return replicator.isSymmetry ? "Mirror" : "Repeat"
    }
}

/// Stays on screen while everything drawn is being mirrored.
struct GuidePill: View {
    let model: EditorModel

    var body: some View {
        if let guide = model.observe({ $0.replicaSession == nil ? $0.guide : nil }) {
            CanvasPill(symbol: "flip.horizontal", dismiss: "Stop mirroring", tip: .stopMirroring,
                       confirm: guide.element == nil ? nil : { model.editor.applyGuide() }) {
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
            CanvasPill(symbol: "hand.tap", dismiss: "Cancel", tip: .cancel) {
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
    let tip: Tip
    /// Turns what the mode made into something permanent.
    var confirm: (() -> Void)?
    let action: () -> Void
    @ViewBuilder let content: Content

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).foregroundStyle(Color.accentColor)
            content
            if let confirm {
                Button("Apply", systemImage: "checkmark", action: confirm)
                    .buttonStyle(BarButtonStyle(.confirm, size: Bar.small))
                    .tooltip(.applyEffects)
            }
            Button(dismiss, systemImage: "xmark", action: action)
                .buttonStyle(BarButtonStyle(.quiet, size: Bar.small))
                .tooltip(tip)
        }
        .font(.subheadline.weight(.semibold))
        .padding(.leading, 14)
        .padding(6)
        .themedGlass()
    }
}

/// Settings of the current tool, next to the canvas rather than in a panel.
struct ToolOptionsBar: View {
    let model: EditorModel

    var body: some View {
        if let layout = model.observe({ $0.guideLayout }) {
            fitted { GuideLayoutOptions(model: model, layout: layout) } pinned: {
                closing { model.editor.finishGuideLayout(apply: $0) }
            }
        } else if let session = model.observe({ $0.traceSession }) {
            fitted { TraceOptionsBar(model: model, session: session) } pinned: {
                closing { $0 ? model.finishTrace() : model.editor.finishTraceSession(apply: false) }
                    .disabled(model.isFinishingTrace)
            }
        } else if let session = model.observe({ $0.simplifySession }) {
            fitted { SimplifyOptions(model: model, session: session) } pinned: {
                closing { model.editor.finishSimplifySession(apply: $0) }
            }
        } else if model.tool == .shapeBuilder {
            fitted { ShapeBuilderOptions(model: model, session: model.observe { $0.shapeBuilder }) } pinned: {
                closing { model.editor.closeShapeBuilder(apply: $0) }
            }
        } else if model.observe({ $0.sourceEdit != nil }) {
            HStack(spacing: 10) {
                Text("Editing original").font(.subheadline.weight(.semibold)).padding(.leading, 10)
                Button("Done", systemImage: "checkmark") { model.editor.finishSourceEdit() }
                    .buttonStyle(BarButtonStyle(.confirm))
                    .tooltip(.done)
            }
        } else if let session = model.observe({ $0.effectSession }) {
            fitted { EffectOptions(model: model, session: session) } pinned: {
                closing { model.editor.closeEffectSession(apply: $0) }
                    // The grips on the canvas come and go with this bar.
                    .onAppear { AccessibilityNotification.LayoutChanged().post() }
                    .onDisappear { AccessibilityNotification.LayoutChanged().post() }
            }
        } else if let session = model.observe({ $0.replicaSession }) {
            fitted { ReplicaOptions(model: model, session: session) } pinned: {
                closing { model.closeReplicaSession(apply: $0) }
            }
        } else if let key = model.observe({ $0.keyTile }) {
            fitted { PatternOptions(model: model, fill: key.fill) }
        } else if let brush = model.style.stroke.brush, model.observe({ $0.showsBrushOptions }) {
            fitted {
                BrushShape(model: model, brush: brush)
                BrushPlacing(model: model, brush: brush)
            }
        } else {
            toolSettings
        }
    }

    /// Scrolls where the window is too narrow for every control.
    /// What is `pinned` stays in reach.
    private func fitted(@ViewBuilder _ content: () -> some View,
                        @ViewBuilder pinned: () -> some View = { EmptyView() }) -> some View {
        // Never squeezed, which would break words in two: it fits or it scrolls.
        let row = HStack(spacing: 8) { content() }.lineLimit(1).fixedSize()
        return HStack(spacing: 8) {
            ViewThatFits(in: .horizontal) {
                row
                ScrollView(.horizontal) { row }.scrollIndicators(.hidden)
                    .environment(\.barScrolls, true)
                    .clipShape(Capsule())
            }
            pinned()
        }
    }

    private func closing(_ close: @escaping (_ apply: Bool) -> Void) -> some View {
        HStack(spacing: 8) {
            Button("Cancel", systemImage: "xmark") { close(false) }.buttonStyle(BarButtonStyle(.cancel))
                .tooltip(.cancel)
            Button("Apply", systemImage: "checkmark") { close(true) }.buttonStyle(BarButtonStyle(.confirm))
                .tooltip(.apply)
        }
    }

    private var toolSettings: some View {
        fitted {
            Each(model.tool.settings, id: \.self) { setting($0) }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 2)
    }

    @ViewBuilder private func setting(_ setting: ToolSetting) -> some View {
        switch setting {
        case .cornerRadius: slider("Corner Radius", \.cornerRadius, 0...100).tooltip(.cornerRadius)
        case .polygonSides: count("Sides", "hexagon", .polygonSides, \.polygonSides, 3...20)
        case .starPoints: count("Points", "star", .starPoints, \.starPoints, 3...50)
        case .starInnerRatio: slider("Inner Radius", \.starInnerRatio, 0.05...2, fraction: 2).tooltip(.starInnerRadius)
        case .spiralDecay: slider("Decay", \.spiralDecay, 10...99).tooltip(.spiralDecay)
        case .eraserSize: slider("Size", \.eraserSize, 2...100).tooltip(.eraserSize)
        case .smoothing: slider("Smoothing", \.smoothing, 0.5...20).tooltip(.smoothing)
        case .widthSource:
            SegmentedCapsule(selection: model.options.widthSource, options: [
                (.fixed, "Even width", "line.diagonal", .widthEven),
                (.pressure, "Width follows pressure", "applepencil.tip", .widthPressure),
                (.speed, "Width follows speed", "hare", .widthSpeed),
            ]) { model.options.widthSource = $0 }
        case .thinEnd:
            if model.options.widthSource != .fixed {
                ValueChip(model: model, title: "Thinnest", symbol: "arrow.down.right.and.arrow.up.left", tip: .thinnest,
                          value: model.options.thinEnd * 100, range: 0...100, unit: "%", interaction: nil) {
                    model.options.thinEnd = $0 / 100
                }
            }
        case .widthProfile:
            WidthProfileRow(model: model, profile: model.style.stroke.profile).frame(width: 330)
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

    private func count(_ title: LocalizedStringKey, _ symbol: String, _ tip: Tip,
                       _ path: WritableKeyPath<ToolOptions, Int>, _ range: ClosedRange<Int>) -> some View {
        let value = model.options[keyPath: path]
        return CountControl(title: title, symbol: symbol, tip: tip, label: "\(value)", value: value, range: range,
                            sliding: { model.setInteracting($0, name: "Adjust Shape") }) {
            model.options[keyPath: path] = $0
        }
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
                (.mirror, "Mirror", "flip.horizontal", .mirrorMode),
                (.rotate, "Rotate", "arrow.triangle.2.circlepath", .rotateMode),
                (.kaleidoscope, "Kaleidoscope", "snowflake", .kaleidoscope),
            ]) { model.editor.setMirrorMode($0) }
            let range = switch replicator.mirrorMode {
            case .mirror: 1...2
            case .rotate: 2...Replicator.maximumOrder
            default: 3...Replicator.maximumOrder
            }
            CountControl(title: "Copies", tip: .replicaCopies, label: "×\(replicator.transforms.count)", value: order,
                         range: range) {
                set(.symmetry(origin: origin, angle: angle, order: $0, reflect: reflect))
            }
            if reflect && order <= 2 {
                toggle("Join halves", "arrow.right.and.line.vertical.and.arrow.left", .joinHalves, isOn: replicator.join) {
                    var next = replicator
                    next.join.toggle()
                    model.editor.setReplicator(next)
                }
            }
        case .grid(let columns, let rows, let step, let stagger):
            repeatMode
            CountControl(title: "Columns", symbol: "arrow.left.and.right", tip: .repeatColumns, label: "\(columns)", value: columns,
                         range: 1...Replicator.maximumSide) {
                set(.grid(columns: $0, rows: rows, step: step, stagger: stagger))
            }
            CountControl(title: "Rows", symbol: "arrow.up.and.down", tip: .repeatRows, label: "\(rows)", value: rows,
                         range: 1...Replicator.maximumSide) {
                set(.grid(columns: columns, rows: $0, step: step, stagger: stagger))
            }
            toggle("Stagger rows", "rectangle.grid.3x2", .staggerRows, isOn: stagger != 0) {
                set(.grid(columns: columns, rows: rows, step: step, stagger: stagger == 0 ? 0.5 : 0))
            }
        case .radial(let center, let count, let sweep):
            repeatMode
            CountControl(title: "Copies", tip: .replicaCopies, label: "×\(count)", value: count, range: 2...Replicator.maximumOrder) {
                set(.radial(center: center, count: $0, sweep: sweep))
            }
        }
        if session.existing != nil || !session.sources.isEmpty {
            toggle("Keep copies linked", "link", .keepLinked, isOn: session.live) {
                model.editor.setReplicaLive(!session.live)
            }
        }
    }

    private var repeatMode: some View {
        SegmentedCapsule(selection: replicator.repeatMode ?? .grid, options: [
            (.grid, "Grid", "square.grid.3x3", .repeatGrid),
            (.radial, "Radial", "circle.dotted", .repeatRadial),
        ]) { model.editor.setRepeatMode($0) }
    }

    private func toggle(_ title: LocalizedStringKey, _ symbol: String, _ tip: Tip, isOn: Bool,
                        action: @escaping () -> Void) -> some View {
        Button(title, systemImage: symbol, action: action)
            .buttonStyle(BarButtonStyle(isOn ? .on : .plain))
            .accessibilityAddTraits(isOn ? .isSelected : [])
            .tooltip(tip)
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
        .tooltip(.patternLayout)

        ValueChip(model: model, title: "Size", symbol: "arrow.up.left.and.arrow.down.right", tip: .patternSize,
                  value: model.observe { $0.patternScale * 100 }, range: 10...400, unit: "%") {
            model.editor.setPattern(scale: $0 / 100)
        }
        ValueChip(model: model, title: "Angle", symbol: "angle", tip: .patternAngle,
                  value: model.observe { $0.patternAngle * 180 / .pi }, range: -180...180, unit: "°") {
            model.editor.setPattern(angle: $0 * .pi / 180)
        }
        ValueChip(model: model, title: "Spacing", symbol: "arrow.left.and.right", tip: .patternSpacing,
                  value: fill.gap.x, range: -20...100, unit: "") { gap in
            model.editor.setPattern { $0.gap = Vec2(gap, gap) }
        }

        ScatterButton(model: model, scatter: fill.scatter)
        Button("Duplicate", systemImage: "plus.square.on.square") { model.duplicatePattern(fill.pattern) }
            .buttonStyle(BarButtonStyle(.plain))
            .tooltip(.duplicatePattern)
        Button("Edit tile", systemImage: "pencil") { model.editor.editTile() }
            .buttonStyle(BarButtonStyle(.plain))
            .tooltip(.editTile)
    }
}

/// How far tiles stray, and how much they follow their neighbours in it.
private struct ScatterButton: View {
    let model: EditorModel
    let scatter: PatternScatter
    @State private var open = false

    var body: some View {
        Button("Scatter", systemImage: "shuffle") { open = true }
            .buttonStyle(BarButtonStyle(scatter.isOn ? .on : .plain))
            .accessibilityAddTraits(scatter.isOn ? .isSelected : [])
            .tooltip(.scatter)
            .popover(isPresented: $open) {
                VStack(spacing: 14) {
                    HStack(spacing: 4) {
                        Text("Scatter").font(.headline)
                        Spacer()
                        Button("Reset", systemImage: "arrow.counterclockwise") {
                            change { $0 = PatternScatter(seed: $0.seed) }
                        }
                        .disabled(!scatter.isOn && scatter.noiseSize == 1)
                        .tooltip(.scatterReset)
                        Button("Shuffle", systemImage: "dice") {
                            change {
                                // Shuffling tiles that all sit still would show nothing.
                                if !$0.isOn { $0 = PatternScatter(turn: 0.25, resize: 0.2, noiseSize: $0.noiseSize) }
                                $0.seed = .random(in: 1...UInt64(UInt32.max))
                            }
                        }
                        .tooltip(.scatterShuffle)
                    }
                    .buttonStyle(BarButtonStyle(.plain))
                    row("Angle", "angle", .scatterAngle, \.turn, 0...1, text: "\(Int((scatter.turn * 180).rounded()))°")
                    row("Size", "arrow.up.left.and.arrow.down.right", .scatterSize, \.resize, 0...1, text: percent(scatter.resize))
                    row("Position", "arrow.up.and.down.and.arrow.left.and.right", .scatterPosition, \.shift, 0...1,
                        text: percent(scatter.shift))
                    Divider()
                    row("Noise size", "water.waves", .scatterNoise, \.noiseSize, PatternScatter.noiseSizes,
                        text: "\(Int(scatter.noiseSize.rounded()))")
                        .disabled(!scatter.isOn)
                }
                .padding(16)
                .frame(width: 300)
                .presentationCompactAdaptation(.popover)
            }
    }

    private func percent(_ share: Double) -> String { "\(Int((share * 100).rounded()))%" }

    private func change(_ change: @escaping (inout PatternScatter) -> Void) {
        model.editor.setPattern { change(&$0.scatter) }
    }

    private func row(_ title: LocalizedStringKey, _ symbol: String, _ tip: Tip,
                     _ path: WritableKeyPath<PatternScatter, Double>,
                     _ range: ClosedRange<Double>, text: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).foregroundStyle(.secondary).frame(width: 24)
                .accessibilityHidden(true)
            Slider(value: Binding(get: { scatter[keyPath: path] }, set: { value in
                change { $0[keyPath: path] = value }
            }), in: range) { model.setInteracting($0, name: "Change Pattern") }
                .accessibilityLabel(Text(title))
                .accessibilityValue(Text(verbatim: text))
            Text(verbatim: text).font(.subheadline.weight(.semibold)).monospacedDigit()
                .frame(width: 44, alignment: .trailing)
                .accessibilityHidden(true)
        }
        .tooltip(tip)
    }
}

extension EnvironmentValues {
    /// Whether the bar around a control scrolls sideways.
    @Entry var barScrolls = false
}

/// Changes a value by sliding sideways over its control. Where the bar itself
/// scrolls, the finger has to rest a moment first.
private struct SlideToChange: ViewModifier {
    let value: Double
    let range: ClosedRange<Double>
    /// How far to slide for a change of one.
    let travel: Double
    let sliding: (Bool) -> Void
    let set: (Double) -> Void
    @Environment(\.barScrolls) private var barScrolls
    /// The value the slide set out from, and the last whole one it set.
    @State private var start: (from: Double, last: Double)?
    @GestureState private var dragging = false
    @State private var holding = false

    private var active: Bool { dragging || holding }

    func body(content: Content) -> some View {
        content
            #if os(iOS)
            .highPriorityGesture(slide, isEnabled: !barScrolls)
            .gesture(HoldAndSlide(isEnabled: barScrolls, holding: $holding, move: move))
            #else
            .highPriorityGesture(slide)
            #endif
            .scaleEffect(active ? 1.06 : 1)
            .animation(.snappy(duration: 0.2), value: active)
            .sensoryFeedback(.selection, trigger: active) { _, now in now }
            // Also comes when the system takes the touch away.
            .onChange(of: active) { _, now in if !now { finish() } }
            .onDisappear(perform: finish)
    }

    private var slide: some Gesture {
        DragGesture(minimumDistance: 6)
            .updating($dragging) { _, dragging, _ in dragging = true }
            .onChanged { move($0.translation.width) }
            .onEnded { _ in finish() }
    }

    private func move(_ distance: Double) {
        if start == nil {
            start = (value, value.rounded())
            sliding(true)
        }
        guard let start else { return }
        let next = min(max((start.from + distance / travel).rounded(), range.lowerBound), range.upperBound)
        guard next != start.last else { return }
        self.start?.last = next
        set(next)
    }

    private func finish() {
        guard start != nil else { return }
        start = nil
        sliding(false)
    }
}

#if os(iOS)
/// A press that turns into a slide. UIKit's recognizer lets a quick swipe
/// through to the scroll view around it, which SwiftUI's gestures do not.
private struct HoldAndSlide: UIGestureRecognizerRepresentable {
    let isEnabled: Bool
    @Binding var holding: Bool
    let move: (Double) -> Void

    final class Coordinator { var start = 0.0 }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let recognizer = UILongPressGestureRecognizer()
        recognizer.minimumPressDuration = 0.2
        recognizer.isEnabled = isEnabled
        return recognizer
    }

    func updateUIGestureRecognizer(_ recognizer: UILongPressGestureRecognizer, context: Context) {
        recognizer.isEnabled = isEnabled
    }

    func handleUIGestureRecognizerAction(_ recognizer: UILongPressGestureRecognizer, context: Context) {
        let x = context.converter.location(in: .global).x
        switch recognizer.state {
        case .began:
            context.coordinator.start = x
            holding = true
        case .changed: move(x - context.coordinator.start)
        default: holding = false
        }
    }
}
#endif

struct ValueChip: View {
    let model: EditorModel
    let title: LocalizedStringKey
    let symbol: String
    var tip: Tip?
    let value: Double
    let range: ClosedRange<Double>
    let unit: String
    /// Names the one step to undo that a drag makes, where it makes any.
    var interaction: String? = "Change Pattern"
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
        .modifier(SlideToChange(value: value, range: range, travel: 320 / (range.upperBound - range.lowerBound),
                                sliding: { if let interaction { model.setInteracting($0, name: interaction) } },
                                set: set))
        .accessibilityLabel(Text(title))
        .accessibilityValue(Text(verbatim: text))
        .tooltip(tip)
        .popover(isPresented: $open) {
            VStack(spacing: 10) {
                HStack {
                    Text(title).font(.headline)
                    Spacer()
                    Text(verbatim: text).monospacedDigit().foregroundStyle(.secondary)
                }
                Slider(value: Binding(get: { min(max(value, range.lowerBound), range.upperBound) }, set: set),
                       in: range) { dragging in
                    if let interaction { model.setInteracting(dragging, name: interaction) }
                }
                .accessibilityLabel(Text(title))
            }
            .padding(16)
            .frame(width: 260)
            .presentationCompactAdaptation(.popover)
        }
    }
}

struct CountControl: View {
    let title: LocalizedStringKey
    var symbol: String?
    var tip: Tip?
    let label: String
    let value: Int
    let range: ClosedRange<Int>
    /// Told when a slide over the control starts and ends.
    var sliding: (Bool) -> Void = { _ in }
    let set: (Int) -> Void

    var body: some View {
        HStack(spacing: 2) {
            if let symbol {
                Image(systemName: symbol).foregroundStyle(.secondary).padding(.leading, 10)
            }
            Button("Fewer", systemImage: "minus") { set(value - 1) }
                .disabled(value <= range.lowerBound)
            Text(verbatim: label).monospacedDigit().lineLimit(1).fixedSize().frame(minWidth: 30)
            Button("More", systemImage: "plus") { set(value + 1) }
                .disabled(value >= range.upperBound)
        }
        .font(.subheadline.weight(.semibold))
        .buttonStyle(BarButtonStyle(.plain))
        .buttonRepeatBehavior(.enabled)
        .background(.fill.tertiary, in: Capsule())
        .contentShape(Capsule())
        .modifier(SlideToChange(value: Double(value), range: Double(range.lowerBound)...Double(range.upperBound),
                                travel: 14, sliding: sliding) { set(Int($0)) })
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(title))
        .tooltip(tip)
    }
}

/// One of a few, on a track with the chosen one raised.
struct SegmentedCapsule<Value: Hashable>: View {
    let selection: Value
    let options: [(value: Value, title: LocalizedStringKey, symbol: String, tip: Tip)]
    let choose: (Value) -> Void

    var body: some View {
        HStack(spacing: 0) {
            Each(options, id: \.value) { option in
                let chosen = option.value == selection
                Button {
                    choose(option.value)
                } label: {
                    Image(systemName: option.symbol)
                        .font(.body.weight(chosen ? .semibold : .regular))
                        .foregroundStyle(chosen ? .primary : .secondary)
                        .frame(width: Bar.control + 8, height: Bar.control - 6)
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
                .tooltip(option.tip)
            }
        }
        .padding(3)
        .background(.fill.tertiary, in: Capsule())
        .animation(.snappy(duration: 0.22), value: selection)
    }
}

/// How large the controls of the bars are: for a finger, or for a pointer.
enum Bar {
    #if os(iOS)
    static let control = 36.0, small = 28.0
    #else
    static let control = 26.0, small = 22.0
    #endif
}

/// The round buttons of the bars: one shape, told apart by tint alone.
struct BarButtonStyle: ButtonStyle {
    enum Kind { case plain, on, quiet, cancel, confirm }

    let kind: Kind
    var size = Bar.control

    init(_ kind: Kind, size: Double = Bar.control) {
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

extension View {
    /// A capsule holding a value or a menu.
    func chip() -> some View {
        font(.subheadline.weight(.semibold))
            .padding(.horizontal, 12)
            .frame(height: Bar.control)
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
