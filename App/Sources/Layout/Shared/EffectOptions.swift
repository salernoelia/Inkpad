import InkCanvas
import InkEditing
import InkGeometry
import InkModel
import SwiftUI

extension WarpStyle {
    var title: LocalizedStringResource {
        switch self {
        case .arc: "Arc"
        case .arcLower: "Arc Lower"
        case .arcUpper: "Arc Upper"
        case .arch: "Arch"
        case .bulge: "Bulge"
        case .shellLower: "Shell Lower"
        case .shellUpper: "Shell Upper"
        case .flag: "Flag"
        case .wave: "Wave"
        case .fish: "Fish"
        case .rise: "Rise"
        case .fisheye: "Fisheye"
        case .inflate: "Inflate"
        case .squeeze: "Squeeze"
        case .twist: "Twist"
        }
    }
}

extension Effect.Kind.Template {
    var title: LocalizedStringResource {
        switch self {
        case .warp: "Warp"
        case .freeDistort: "Free Distort"
        case .twirl: "Twirl"
        case .puckerBloat: "Pucker & Bloat"
        case .roundCorners: "Round Corners"
        case .zigzag: "Zigzag"
        case .roughen: "Roughen"
        case .tweak: "Tweak"
        case .offset: "Offset Path"
        }
    }

    var symbol: String {
        switch self {
        case .warp: "flag"
        case .freeDistort: "skew"
        case .twirl: "tornado"
        case .puckerBloat: "sparkle"
        case .roundCorners: "app"
        case .zigzag: "waveform.path"
        case .roughen: "water.waves"
        case .tweak: "scribble.variable"
        case .offset: "square.on.square.squareshape.controlhandles"
        }
    }
}

extension Effect.Kind {
    var title: LocalizedStringResource {
        switch self {
        case .warp(let warp): warp.style.title
        case .envelope(let mesh) where mesh.columns > 1 || mesh.rows > 1: "Mesh"
        default: template.title
        }
    }
}

extension EditorModel {
    /// Moves on to a preset, easing into it unless motion is unwelcome.
    func chooseWarp(_ style: WarpStyle, animated: Bool) {
        guard case .warp(let current) = observe({ $0.effectSession?.kind }) else { return }
        var target = current
        target.style = style
        if target.bend == 0 { target.bend = 0.5 }
        effectAnimation?.cancel()
        guard animated, target != current else {
            editor.setEffect(.warp(target))
            editor.previewEffect(nil)
            return
        }
        let duration = 0.15
        let from = current.style == style ? current.bend : 0
        effectAnimation = Task { [weak self] in
            let start = ContinuousClock.now
            while !Task.isCancelled {
                let elapsed = (ContinuousClock.now - start) / .seconds(1)
                guard elapsed < duration else { break }
                let t = elapsed / duration
                var step = target
                step.bend = from + (target.bend - from) * t * (2 - t)
                self?.editor.previewEffect(.warp(step))
                try? await Task.sleep(for: .milliseconds(12))
            }
            // Whatever cancelled this has already moved on.
            if !Task.isCancelled { self?.editor.setEffect(.warp(target)) }
        }
    }
}

/// A small grid run through the preset itself.
struct WarpIcon: View {
    let style: WarpStyle
    var axis = WarpAxis.horizontal

    private static func lines(_ style: WarpStyle, _ axis: WarpAxis) -> [PathData] {
        let box = Rect(x: 0, y: 0, width: 100, height: 64)
        let field = WarpField(Warp(style, bend: 0.5, axis: axis), box: box)
        var resampler = PathResampler(tolerance: 1)
        var lines = [PathData.rectangle(box)]
        for x in [25.0, 50, 75] { lines.append(PathData(points: [Vec2(x, 0), Vec2(x, 64)])) }
        lines.append(PathData(points: [Vec2(0, 32), Vec2(100, 32)]))
        return lines.map { resampler.deform($0, by: field) }
    }

    var body: some View {
        let lines = Self.lines(style, axis)
        // Shapes, as a canvas stays blank in the rows of a list.
        ZStack {
            Mesh(lines: Array(lines.prefix(1)), bounds: Rect.union(lines.map(\.bounds))).stroke(lineWidth: 1.5)
            Mesh(lines: Array(lines.dropFirst()), bounds: Rect.union(lines.map(\.bounds))).stroke(lineWidth: 0.75)
        }
        .frame(width: 30, height: 24)
        .accessibilityHidden(true)
    }

    private struct Mesh: Shape {
        let lines: [PathData]
        let bounds: Rect?

        func path(in frame: CGRect) -> Path {
            var path = Path()
            guard let bounds, bounds.width > 0, bounds.height > 0 else { return path }
            let scale = min((frame.width - 2) / bounds.width, (frame.height - 2) / bounds.height)
            func point(_ p: Vec2) -> CGPoint {
                CGPoint(x: frame.midX + (p.x - bounds.midX) * scale, y: frame.midY + (p.y - bounds.midY) * scale)
            }
            for line in lines {
                for (n, segment) in line.segments.enumerated() {
                    if n == 0 { path.move(to: point(segment.point(at: 0))) }
                    for step in 1...6 { path.addLine(to: point(segment.point(at: Double(step) / 6))) }
                }
            }
            return path
        }
    }
}

/// Settings of the effect whose cage is on the canvas.
struct EffectOptions: View {
    let model: EditorModel
    let session: EffectSession
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if let kind = session.kind {
            controls(kind)
            if !session.stack.effects.isEmpty {
                toggle("Distort stroke", "lineweight", .distortStroke, isOn: session.stack.distortStroke) {
                    model.editor.setDistortStroke(!session.stack.distortStroke)
                }
            }
            more(kind)
        }
    }

    @ViewBuilder private func controls(_ kind: Effect.Kind) -> some View {
        switch kind {
        case .warp(let warp):
            presets(warp)
            separator
            HStack(spacing: 6) {
                Slider(value: Binding(get: { warp.bend }, set: { bend in
                    var next = warp
                    next.bend = abs(bend) < 0.03 ? 0 : bend
                    set(.warp(next))
                }), in: -1...1)
                    .frame(width: 120)
                    .accessibilityLabel("Bend")
                    .tooltip(.warpBend)
                Text(verbatim: "\(Int((warp.bend * 100).rounded()))%")
                    .font(.subheadline.weight(.semibold)).monospacedDigit()
                    .frame(width: 48, alignment: .trailing)
                    .accessibilityHidden(true)
            }
            Button("Direction", systemImage: warp.axis == .horizontal ? "arrow.left.and.right" : "arrow.up.and.down") {
                var next = warp
                next.axis = warp.axis == .horizontal ? .vertical : .horizontal
                set(.warp(next))
            }
            .buttonStyle(BarButtonStyle(.plain))
            .accessibilityValue(warp.axis == .horizontal ? Text("Horizontal") : Text("Vertical"))
            .tooltip(.warpDirection)
            Button("Convert to Mesh", systemImage: "grid") { model.editor.convertToMesh() }
                .buttonStyle(BarButtonStyle(.plain))
                .tooltip(.convertToMesh)
        case .envelope(let mesh):
            CountControl(title: "Columns", symbol: "arrow.left.and.right", tip: .meshColumns, label: "\(mesh.columns)", value: mesh.columns,
                         range: 1...Envelope.maximumSide) { model.editor.setMesh(columns: $0, rows: mesh.rows) }
            CountControl(title: "Rows", symbol: "arrow.up.and.down", tip: .meshRows, label: "\(mesh.rows)", value: mesh.rows,
                         range: 1...Envelope.maximumSide) { model.editor.setMesh(columns: mesh.columns, rows: $0) }
        case .twirl(let angle):
            chip("Angle", "angle", .twirlAngle, angle * 180 / .pi, -360...360, "°") { set(.twirl(angle: $0 * .pi / 180)) }
        case .puckerBloat(let amount):
            chip("Amount", "sparkle", .puckerAmount, amount * 100, -100...100, "%") { set(.puckerBloat(amount: $0 / 100)) }
        case .roundCorners(let radius):
            chip("Corner Radius", "app", .roundRadius, radius, 0...reach) { set(.roundCorners(radius: $0)) }
        case .zigzag(let amplitude, let ridges, let smooth):
            chip("Size", "arrow.up.and.down", .zigzagSize, amplitude, -reach...reach) {
                set(.zigzag(amplitude: $0, ridges: ridges, smooth: smooth))
            }
            CountControl(title: "Ridges", tip: .zigzagRidges, label: "\(ridges)", value: ridges, range: 1...50) {
                set(.zigzag(amplitude: amplitude, ridges: $0, smooth: smooth))
            }
            toggle("Smooth", "point.topleft.down.to.point.bottomright.curvepath", .zigzagSmooth, isOn: smooth) {
                set(.zigzag(amplitude: amplitude, ridges: ridges, smooth: !smooth))
            }
        case .roughen(let size, let detail, let smooth, let seed):
            chip("Size", "arrow.up.and.down", .roughenSize, size, 0...reach) {
                set(.roughen(size: $0, detail: detail, smooth: smooth, seed: seed))
            }
            chip("Detail", "waveform", .roughenDetail, detail, 1...60) {
                set(.roughen(size: size, detail: $0.rounded(), smooth: smooth, seed: seed))
            }
            dice { set(.roughen(size: size, detail: detail, smooth: smooth, seed: seed &+ 1)) }
        case .tweak(let amount, let seed):
            chip("Horizontal", "arrow.left.and.right", .tweakHorizontal, amount.x, 0...reach) {
                set(.tweak(amount: Vec2($0, amount.y), seed: seed))
            }
            chip("Vertical", "arrow.up.and.down", .tweakVertical, amount.y, 0...reach) {
                set(.tweak(amount: Vec2(amount.x, $0), seed: seed))
            }
            dice { set(.tweak(amount: amount, seed: seed &+ 1)) }
        case .offset(let distance, let join):
            chip("Distance", "arrow.left.and.right", .offsetDistance, distance, -reach...reach) { set(.offset(distance: $0, join: join)) }
            SegmentedCapsule(selection: join, options: [
                (.miter, "Miter", "square", .joinMiter), (.round, "Round", "app", .joinRound),
                (.bevel, "Bevel", "octagon", .joinBevel),
            ]) { set(.offset(distance: distance, join: $0)) }
        }
    }

    private func presets(_ warp: Warp) -> some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing: 2) {
                    Each(WarpStyle.allCases, id: \.self) { style in
                        let chosen = style == warp.style && warp.bend != 0
                        Button { model.chooseWarp(style, animated: !reduceMotion) } label: {
                            WarpIcon(style: style, axis: warp.axis)
                                .foregroundStyle(chosen ? Color.accentColor : .primary)
                                .frame(width: Bar.control + 8, height: Bar.control)
                                .background(chosen ? Color.accentColor.opacity(0.16) : .clear, in: Capsule())
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text(style.title))
                        .accessibilityAddTraits(chosen ? .isSelected : [])
                        .tooltip(Tip(style.title, Tip.warpPreset.use))
                        // A mouse or a hovering Pencil tries it on.
                        .onHover { inside in
                            var trial = warp
                            trial.style = style
                            if trial.bend == 0 { trial.bend = 0.5 }
                            model.editor.previewEffect(inside ? .warp(trial) : nil)
                        }
                        .id(style)
                    }
                }
            }
            .scrollIndicators(.hidden)
            // Half a preset at the edge says that there are more.
            .frame(width: 252)
            .clipShape(Capsule())
            .onAppear { proxy.scrollTo(warp.style, anchor: .center) }
        }
    }

    private func more(_ kind: Effect.Kind) -> some View {
        Menu {
            Picker("Effect", selection: Binding(get: { kind.template }, set: { model.editor.setEffect($0) })) {
                ForEach(Effect.Kind.Template.allCases, id: \.self) {
                    Label(String(localized: $0.title), systemImage: $0.symbol).tag($0)
                }
            }
            .pickerStyle(.inline)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: kind.template.symbol)
                Image(systemName: "chevron.up.chevron.down").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
            }
            .chip()
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Effect")
        .accessibilityValue(Text(kind.template.title))
        .tooltip(.effectKind)
    }

    /// The largest length worth offering for the object at hand.
    private var reach: Double {
        guard let box = model.observe({ $0.effectSessionBox }) else { return 100 }
        return max(4, (max(box.width, box.height) / 2).rounded(.up))
    }

    private func set(_ kind: Effect.Kind) { model.editor.setEffect(kind) }

    private func chip(_ title: LocalizedStringKey, _ symbol: String, _ tip: Tip, _ value: Double,
                      _ range: ClosedRange<Double>, _ unit: String = "", set: @escaping (Double) -> Void) -> some View {
        ValueChip(model: model, title: title, symbol: symbol, tip: tip, value: value, range: range, unit: unit,
                  interaction: nil, set: set)
    }

    private func dice(_ action: @escaping () -> Void) -> some View {
        Button("Shuffle", systemImage: "dice", action: action).buttonStyle(BarButtonStyle(.plain))
            .tooltip(.effectShuffle)
    }

    private var separator: some View {
        Rectangle().fill(.separator).frame(width: 1, height: 22)
    }

    private func toggle(_ title: LocalizedStringKey, _ symbol: String, _ tip: Tip, isOn: Bool,
                        action: @escaping () -> Void) -> some View {
        Button(title, systemImage: symbol, action: action)
            .buttonStyle(BarButtonStyle(isOn ? .on : .plain))
            .accessibilityAddTraits(isOn ? .isSelected : [])
            .tooltip(tip)
    }
}

/// The grips of an effect for VoiceOver and Switch Control, which cannot drag
/// what is drawn on the canvas. Touches go through to it.
struct EffectGrips: View {
    let model: EditorModel

    var body: some View {
        let controls = model.observe { $0.effectControls }
        ZStack(alignment: .topLeading) {
            ForEach(controls, id: \.handle) { control in
                let point = model.canvas.viewport.toView(control.point)
                Color.clear
                    .frame(width: 44, height: 44)
                    .accessibilityElement()
                    .accessibilityLabel(Text(verbatim: control.handle.title))
                    .accessibilityValue(Text(verbatim: control.value))
                    .accessibilityAdjustableAction { direction in
                        model.editor.adjustEffect(control.handle, by: direction == .increment ? 1 : -1)
                    }
                    .offset(x: point.x - 22, y: point.y - 22)
            }
        }
        .allowsHitTesting(false)
    }
}
