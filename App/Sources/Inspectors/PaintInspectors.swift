import InkCoreGraphics
import InkEditing
import InkGeometry
import InkModel
import SwiftUI

struct FillInspector: View {
    let model: EditorModel

    private enum Kind: Hashable { case none, color, gradient }

    var body: some View {
        let fill = model.style.fill
        let kind: Kind = switch fill {
        case nil: .none
        case .color: .color
        case .gradient: .gradient
        }
        VStack(alignment: .leading, spacing: 12) {
            Picker("Fill", selection: Binding(get: { kind }, set: { setKind($0, from: fill) })) {
                Text("None").tag(Kind.none)
                Text("Color").tag(Kind.color)
                Text("Gradient").tag(Kind.gradient)
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            switch fill {
            case .color(let color):
                InkColorPicker(title: "Color", color: color) { model.applyContinuously(.fill(.color($0))) }
                SwatchGrid(current: color) { model.apply(.fill(.color($0))) }
            case .gradient(let gradient):
                GradientEditor(model: model, gradient: gradient)
            case nil:
                SwatchGrid(current: nil) { model.apply(.fill(.color($0))) }
            }
        }
    }

    private func setKind(_ kind: Kind, from fill: Fill?) {
        switch kind {
        case .none:
            model.apply(.fill(nil))
        case .color:
            model.apply(.fill(.color(fill?.gradient?.stops.first?.color ?? .white)))
        case .gradient:
            let start = fill?.color ?? .white
            model.apply(.fill(.gradient(InkGradient(stops: [
                GradientStop(color: start, ratio: 0), GradientStop(color: .black, ratio: 1),
            ]))))
        }
    }
}

struct GradientEditor: View {
    let model: EditorModel
    let gradient: InkGradient
    @State private var selected = 0
    @State private var dragging = false

    private var index: Int { min(selected, gradient.stops.count - 1) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("Type", selection: Binding(get: { gradient.kind }, set: { kind in
                var updated = gradient
                updated.kind = kind
                update(updated)
            })) {
                Text("Linear").tag(InkGradient.Kind.linear)
                Text("Radial").tag(InkGradient.Kind.radial)
            }
            .pickerStyle(.segmented)

            bar

            InkColorPicker(title: "Stop Color", color: gradient.stops[index].color) { color in
                var stops = gradient.stops
                stops[index].color = color
                model.applyContinuously(.fill(.gradient(gradient.replacingStops(stops))))
            }
            SwatchGrid(current: gradient.stops[index].color) { color in
                var stops = gradient.stops
                stops[index].color = color
                update(gradient.replacingStops(stops))
            }
            HStack {
                Button("Delete Stop", systemImage: "minus") {
                    update(gradient.removingStop(at: index))
                    selected = max(0, index - 1)
                }
                .disabled(gradient.stops.count <= 2)
                Spacer()
                Button("Reverse", systemImage: "arrow.left.arrow.right") { update(gradient.reversed()) }
                Button("Distribute", systemImage: "distribute.horizontal") { update(gradient.distributedEvenly()) }
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.bordered)

            GradientSwatchGrid(current: gradient) { update($0) }
        }
    }

    private func update(_ gradient: InkGradient) {
        model.apply(.fill(.gradient(gradient)))
    }

    /// Tap the bar to add a stop; drag a stop to move it.
    private var bar: some View {
        GeometryReader { geometry in
            let width = geometry.size.width - 20
            ZStack(alignment: .leading) {
                LinearGradient(stops: gradient.stops.map { .init(color: $0.color.color, location: $0.ratio) },
                               startPoint: .leading, endPoint: .trailing)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.secondary.opacity(0.5)))
                    .padding(.horizontal, 10)
                    .onTapGesture(coordinateSpace: .local) { location in
                        let ratio = min(1, max(0, location.x / max(1, width)))
                        let updated = gradient.addingStop(at: ratio)
                        update(updated)
                        selected = updated.stops.firstIndex { $0.ratio == ratio } ?? 0
                    }
                ForEach(Array(gradient.stops.enumerated()), id: \.offset) { offset, stop in
                    Circle()
                        .fill(stop.color.color)
                        .overlay(Circle().strokeBorder(.white, lineWidth: 2))
                        .overlay(Circle().strokeBorder(offset == index ? Color.accentColor : .black.opacity(0.3),
                                                       lineWidth: offset == index ? 3 : 1).padding(-2))
                        .frame(width: 20, height: 20)
                        .offset(x: stop.ratio * width)
                        .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named("gradientBar"))
                            .onChanged { drag in
                                if !dragging {
                                    dragging = true
                                    selected = offset
                                    model.setInteracting(true, name: "Move Gradient Stop")
                                }
                                var stops = gradient.stops
                                let ratio = min(1, max(0, (drag.location.x - 10) / max(1, width)))
                                stops[index].ratio = ratio
                                let updated = gradient.replacingStops(stops)
                                selected = updated.stops.firstIndex { $0 == stops[index] } ?? index
                                update(updated)
                            }
                            .onEnded { _ in
                                dragging = false
                                model.setInteracting(false, name: "Move Gradient Stop")
                            })
                        .onTapGesture { selected = offset }
                        .accessibilityLabel(Text("Gradient stop at \(Int(stop.ratio * 100)) percent"))
                }
            }
            .coordinateSpace(.named("gradientBar"))
        }
        .frame(height: 28)
    }
}

struct StrokeInspector: View {
    let model: EditorModel

    private static let dashes: [(LocalizedStringKey, [Double])] = [
        ("Solid", []), ("Dashed", [8, 4]), ("Long Dash", [16, 6]), ("Dotted", [0, 4]), ("Dash Dot", [12, 4, 2, 4]),
    ]

    var body: some View {
        let style = model.style
        VStack(alignment: .leading, spacing: 12) {
            Toggle("Stroke", isOn: Binding(get: { style.strokeVisible }, set: { model.apply(.strokeVisible($0)) }))
            Group {
                InkColorPicker(title: "Color", color: style.stroke.color) { model.applyContinuously(.strokeColor($0)) }
                SwatchGrid(current: style.stroke.color) { model.apply(.strokeColor($0)) }
                ValueSlider(title: "Width", value: style.stroke.width, range: 0...100, exponent: 2,
                            onEditing: { model.setInteracting($0, name: "Change Stroke") }) {
                    model.apply(.strokeWidth($0))
                }
                Picker("Cap", selection: Binding(get: { style.stroke.cap }, set: { model.apply(.strokeCap($0)) })) {
                    Text("Butt").tag(LineCap.butt)
                    Text("Round").tag(LineCap.round)
                    Text("Square").tag(LineCap.square)
                }
                .pickerStyle(.segmented)
                Picker("Join", selection: Binding(get: { style.stroke.join }, set: { model.apply(.strokeJoin($0)) })) {
                    Text("Miter").tag(LineJoin.miter)
                    Text("Round").tag(LineJoin.round)
                    Text("Bevel").tag(LineJoin.bevel)
                }
                .pickerStyle(.segmented)
                Picker("Dash", selection: Binding(get: { style.stroke.dash }, set: { model.apply(.dash($0)) })) {
                    ForEach(Self.dashes, id: \.1) { name, pattern in Text(name).tag(pattern) }
                    if !Self.dashes.contains(where: { $0.1 == style.stroke.dash }) {
                        Text("Custom").tag(style.stroke.dash)
                    }
                }
                DashEditor(dash: style.stroke.dash) { model.apply(.dash($0)) }
                ArrowPicker(title: "Start", selection: style.stroke.startArrow, atStart: true) { model.apply(.startArrow($0)) }
                ArrowPicker(title: "End", selection: style.stroke.endArrow, atStart: false) { model.apply(.endArrow($0)) }
            }
            .disabled(!style.strokeVisible)
        }
    }
}

/// Exact dash and gap lengths, as two pairs.
private struct DashEditor: View {
    let dash: [Double]
    let onChange: ([Double]) -> Void

    var body: some View {
        HStack {
            ForEach(0..<4, id: \.self) { index in
                TextField("0", value: Binding(
                    get: { index < dash.count ? dash[index] : 0 },
                    set: { value in
                        var values = (0..<4).map { $0 < dash.count ? dash[$0] : 0 }
                        values[index] = max(0, value)
                        while values.last == 0 { values.removeLast() }
                        onChange(values)
                    }), format: .number)
                    .textFieldStyle(.roundedBorder)
                    .labelsHidden()
                    .accessibilityLabel(index % 2 == 0 ? Text("Dash length") : Text("Gap length"))
            }
        }
    }
}

private struct ArrowPicker: View {
    let title: LocalizedStringKey
    let selection: ArrowheadKind?
    let atStart: Bool
    let onPick: (ArrowheadKind?) -> Void

    var body: some View {
        LabeledContent(title) {
            Menu {
                Button("None") { onPick(nil) }
                ForEach(ArrowheadKind.allCases, id: \.self) { kind in
                    Button {
                        onPick(kind)
                    } label: {
                        Label {
                            Text(verbatim: kind.rawValue.capitalized)
                        } icon: {
                            Image(decorative: ArrowPreview.image(kind, atStart: atStart), scale: 2)
                                .renderingMode(.template)
                        }
                    }
                }
            } label: {
                if let selection {
                    Image(decorative: ArrowPreview.image(selection, atStart: atStart), scale: 2)
                        .renderingMode(.template)
                        .accessibilityLabel(Text(verbatim: selection.rawValue))
                } else {
                    Text("None")
                }
            }
        }
    }
}

@MainActor
private enum ArrowPreview {
    private static var cache: [String: CGImage] = [:]

    static func image(_ kind: ArrowheadKind, atStart: Bool) -> CGImage {
        let key = "\(kind.rawValue)-\(atStart)"
        if let image = cache[key] { return image }
        var drawing = Drawing(size: Size2(40, 16))
        let line = atStart ? PathData.line(from: Vec2(36, 8), to: Vec2(4, 8)) : .line(from: Vec2(4, 8), to: Vec2(36, 8))
        drawing.append(Element(content: .path(line, Style(stroke: LineStyle(width: 2, endArrow: kind)))))
        let image = try! DrawingExporter().image(drawing, scale: 2)
        cache[key] = image
        return image
    }
}
