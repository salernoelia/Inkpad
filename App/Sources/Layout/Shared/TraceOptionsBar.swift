import InkCoreGraphics
import InkEditing
import InkTrace
import SwiftUI

/// Works out the shapes of the image being traced, away from the main thread, whenever its settings change.
@MainActor
final class TraceRunner {
    /// A small copy answers at once; the shapes that stay are made from a large one.
    private static let previewSize = 1000, finalSize = 2500

    private let editor: Editor
    private let tracer = Tracer()
    private var task: Task<Void, Never>?
    private var asked: TraceOptions?
    private var isFinishing = false { didSet { onFinishing(isFinishing) } }
    private let onFinishing: (Bool) -> Void
    private var pixels: PixelBuffer?

    /// `onFinishing` hears when the shapes that stay are being made.
    init(editor: Editor, onFinishing: @escaping (Bool) -> Void) {
        self.editor = editor
        self.onFinishing = onFinishing
    }

    func update() {
        guard let session = editor.traceSession else {
            guard asked != nil else { return }
            task?.cancel()
            (task, asked, pixels, isFinishing) = (nil, nil, nil, false)
            return
        }
        guard !isFinishing, session.options != asked else { return }
        asked = session.options
        run(Self.previewSize) { [editor] result in editor.showTrace(result, for: session.options) }
    }

    /// Makes the shapes that stay and ends the session with them.
    func finish() {
        guard let session = editor.traceSession, !isFinishing else { return }
        isFinishing = true
        run(Self.finalSize) { [editor] result in
            if result != nil { editor.showTrace(result, for: session.options) }
            editor.finishTraceSession()
        }
    }

    private func run(_ size: Int, _ done: @escaping @MainActor (TraceResult?) -> Void) {
        guard let session = editor.traceSession, let asset = editor.drawing.images[session.image] else { return }
        let kept = size == Self.previewSize ? pixels : nil
        task?.cancel()
        task = Task { [tracer] in
            let source = await Task.detached(priority: .userInitiated) { kept ?? PixelBuffer(asset, maxPixel: size) }.value
            guard !Task.isCancelled else { return }
            if size == Self.previewSize { pixels = source }
            var result: TraceResult?
            if let source { result = await tracer.trace(source, session.options) }
            guard !Task.isCancelled, editor.traceSession?.element == session.element else { return }
            done(result)
        }
    }
}

extension TracePreset {
    var title: LocalizedStringResource {
        switch self {
        case .automatic: "Automatic"
        case .logo: "Logo"
        case .sketch: "Sketch"
        case .photo: "Photo"
        case .blackAndWhite: "Black and White"
        }
    }

    var symbol: String {
        switch self {
        case .automatic: "a.circle"
        case .logo: "seal"
        case .sketch: "pencil.and.scribble"
        case .photo: "photo"
        case .blackAndWhite: "circle.lefthalf.filled"
        }
    }
}

/// How an image is turned into shapes.
struct TraceOptionsBar: View {
    let model: EditorModel
    let session: TraceSession

    private var options: TraceOptions { session.options }
    private var preset: TracePreset? { TracePreset(options) }

    var body: some View {
        presets
        if !options.isMonochrome {
            CountControl(title: "Colors", symbol: "paintpalette", tip: .traceColors,
                         label: options.colors.map(String.init) ?? String(localized: "Auto"),
                         value: options.colors ?? 1, range: 1...TraceOptions.colorRange.upperBound) { count in
                change { $0.colors = count < TraceOptions.colorRange.lowerBound ? nil : count }
            }
        }
        chip("Detail", "point.3.connected.trianglepath.dotted", .traceDetail, options.detail, 0...100, "%") { value in change { $0.detail = value } }
        chip("Smoothness", "scribble", .traceSmoothness, options.smoothness, 0...100, "%") { value in change { $0.smoothness = value } }
        chip("Ignore specks", "circle.dotted", .traceSpecks, options.specks, 0...100, " px") { value in change { $0.specks = value } }
        toggle("Leave out white", "square.slash", .traceWhite, options.ignoresWhite) { change { $0.ignoresWhite.toggle() } }
        toggle("Edges meet", "square.split.2x1", .traceAbut, options.abuts) { change { $0.abuts.toggle() } }
        toggle("Keep the image", "photo.badge.checkmark", .traceKeepImage, session.keepsImage) { model.editor.setTrace(keepsImage: !session.keepsImage) }
        toggle("Show Points", "point.topleft.down.curvedto.point.bottomright.up", .tracePoints, session.showsPoints) {
            model.editor.setTrace(showsPoints: !session.showsPoints)
        }
        CompareButton { model.editor.setTrace(compares: $0) }
        outcome
    }

    private var presets: some View {
        Menu {
            Picker("Preset", selection: Binding(get: { preset }, set: { if let new = $0 { model.editor.setTrace(new.options) } })) {
                ForEach(TracePreset.allCases, id: \.self) {
                    Label(String(localized: $0.title), systemImage: $0.symbol).tag(TracePreset?.some($0))
                }
            }
            .pickerStyle(.inline)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: preset?.symbol ?? "slider.horizontal.3")
                Image(systemName: "chevron.up.chevron.down").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
            }
            .chip()
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Preset"))
        .accessibilityValue(preset.map { Text($0.title) } ?? Text("Custom"))
        .tooltip(.tracePreset)
    }

    /// How much there is to edit, or that there is nothing. The colours are there to see on the canvas.
    private var outcome: some View {
        HStack(spacing: 6) {
            ZStack {
                if session.isBusy || model.isFinishingTrace {
                    ProgressView().controlSize(.small)
                } else if session.isHeavy {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                } else if session.result != nil {
                    Image(systemName: "smallcircle.filled.circle")
                }
            }
            // The same size for each, so that the bar does not jump.
            .frame(width: 20, height: 20)
            if let result = session.result {
                Text(result.anchorCount, format: .number)
                    .monospacedDigit()
                    .contentTransition(.numericText(value: Double(result.anchorCount)))
            } else if !session.isBusy {
                Text("Nothing to trace")
            }
        }
        .font(.subheadline.weight(.medium))
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .fixedSize()
        .padding(.horizontal, 4)
        .animation(.snappy(duration: 0.2), value: session.result?.anchorCount)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(session.result.map { Text("\($0.anchorCount) anchors") } ?? Text("Nothing to trace"))
        .accessibilityValue(session.isHeavy ? Text("Many anchors; editing may be slow") : Text(verbatim: ""))
        .help(session.isHeavy ? Text("Many anchors; editing may be slow")
              : session.result.map { Text("\($0.anchorCount) anchors") } ?? Text(verbatim: ""))
    }

    private func change(_ body: (inout TraceOptions) -> Void) {
        var options = options
        body(&options)
        model.editor.setTrace(options)
    }

    private func chip(_ title: LocalizedStringKey, _ symbol: String, _ tip: Tip, _ value: Double, _ range: ClosedRange<Double>,
                      _ unit: String, set: @escaping (Double) -> Void) -> some View {
        ValueChip(model: model, title: title, symbol: symbol, tip: tip, value: value, range: range, unit: unit,
                  interaction: nil) { set($0.rounded()) }
    }

    private func toggle(_ title: LocalizedStringKey, _ symbol: String, _ tip: Tip, _ isOn: Bool,
                        _ action: @escaping () -> Void) -> some View {
        Button(title, systemImage: symbol, action: action)
            .buttonStyle(BarButtonStyle(isOn ? .on : .plain))
            .accessibilityAddTraits(isOn ? .isSelected : [])
            .tooltip(tip)
    }
}

/// Shows the image for as long as it is held.
private struct CompareButton: View {
    let show: (Bool) -> Void
    @GestureState private var isHeld = false
    @State private var isLocked = false

    var body: some View {
        Image(systemName: "eye")
            .font(.system(size: Bar.control * 0.42, weight: .semibold))
            .foregroundStyle(isHeld || isLocked ? Color.accentColor : .primary)
            .frame(width: Bar.control, height: Bar.control)
            .contentShape(Circle())
            .gesture(DragGesture(minimumDistance: 0).updating($isHeld) { _, held, _ in held = true })
            .onChange(of: isHeld) { _, held in show(held) }
            .tooltip(.traceCompare)
            .accessibilityElement()
            .accessibilityLabel(Text("Hold to compare"))
            .accessibilityAddTraits(isLocked ? [.isButton, .isSelected] : .isButton)
            // Holding is no use without seeing; a double tap switches back and forth.
            .accessibilityAction {
                isLocked.toggle()
                show(isLocked)
            }
    }
}
