import InkCoreGraphics
import InkEditing
import InkGeometry
import InkModel
import SwiftUI

struct FillInspector: View {
    let model: EditorModel

    private enum Kind: Hashable { case none, color, gradient, pattern }

    /// Set while the pattern tab is open before a pattern has been chosen, so
    /// that opening it leaves the selection, which may become a tile, alone.
    @State private var browsing = false

    var body: some View {
        let fill = model.style.fill
        let applied: Kind = switch fill {
        case nil: .none
        case .color: .color
        case .gradient: .gradient
        case .pattern: .pattern
        }
        let kind = browsing ? .pattern : applied
        VStack(alignment: .leading, spacing: Panel.spacing) {
            PageRow(title: "Fill", selection: kind,
                    pages: [(.none, "None"), (.color, "Color"), (.gradient, "Gradient"), (.pattern, "Pattern")],
                    tip: fillTip) {
                setKind($0, from: fill)
            }

            if kind == .pattern {
                PatternPicker(model: model, current: fill?.pattern?.pattern) { id in
                    var use = fill?.pattern ?? PatternFill(pattern: id)
                    use.pattern = id
                    model.apply(.fill(.pattern(use)))
                }
            } else { switch fill {
            case .color(let color):
                PaintColor(color: color, onEditing: { model.setInteracting($0, name: "Change Color") }) {
                    model.apply(.fill(.color($0)))
                }
            case .gradient(let gradient):
                GradientEditor(model: model, gradient: gradient)
            case nil:
                SwatchGrid(current: nil) { model.apply(.fill(.color($0))) }
            case .pattern:
                EmptyView()
            } }
        }
    }

    private func fillTip(_ kind: Kind) -> Tip {
        switch kind {
        case .none: .fillNone
        case .color: .fillColor
        case .gradient: .fillGradient
        case .pattern: .fillPattern
        }
    }

    private func setKind(_ kind: Kind, from fill: Fill?) {
        browsing = kind == .pattern && fill?.pattern == nil
        switch kind {
        case .pattern:
            break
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

/// The tiles of this drawing and the ready-made ones.
private struct PatternPicker: View {
    let model: EditorModel
    let current: PatternID?
    let pick: (PatternID) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let own = model.observe { $0.drawing.patterns }
        let tiles = PatternTile.presets.map { (id: $0.id, tile: own[$0.id] ?? $0.tile) }
            + own.filter { PatternTile.preset($0.key) == nil }
                .sorted { $0.value.name.localizedStandardCompare($1.value.name) == .orderedAscending }
                .map { (id: $0.key, tile: $0.value) }
        LazyVGrid(columns: [GridItem(.adaptive(minimum: Panel.tile), spacing: Panel.tile / 5)], spacing: Panel.tile / 5) {
            ForEach(tiles, id: \.id) { item in
                Button {
                    pick(item.id)
                } label: {
                    PatternSwatch(tile: item.tile)
                        .frame(width: Panel.tile, height: Panel.tile)
                        .clipShape(Circle())
                        .overlay {
                            Circle().strokeBorder(current == item.id ? Color.accentColor : .primary.opacity(0.18),
                                                  lineWidth: current == item.id ? 2.5 : 1)
                        }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(verbatim: item.tile.name))
                .tooltip(Tip("\(item.tile.name)", Tip.patternSwatch.use))
                .contextMenu {
                    Button("Edit", systemImage: "pencil") { edit(item.id) }
                    Button("Duplicate", systemImage: "plus.square.on.square") { model.duplicatePattern(item.id) }
                    if PatternTile.preset(item.id) == nil {
                        Button("Delete", systemImage: "trash", role: .destructive) { model.editor.deletePattern(item.id) }
                    }
                }
            }
            Button {
                model.editor.makePattern()
            } label: {
                Image(systemName: "plus")
                    .font(.title3)
                    .frame(width: Panel.tile, height: Panel.tile)
                    .background(.fill.tertiary, in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .disabled(model.observe { !$0.canMakePattern })
            .accessibilityLabel("Make pattern from selection")
            .tooltip(.makePattern)
        }
        // While it is open its colours are changed on the canvas.
        .disabled(model.observe { $0.tileEdit != nil })
        if let id = current, let tile = own[id] ?? PatternTile.preset(id),
           model.observe({ $0.tileEdit == nil }) {
            PatternColors(model: model, id: id, tile: tile) { edit(id) }.id(id)
        }
    }

    private func edit(_ id: PatternID) {
        #if os(iOS)
        dismiss()
        #endif
        model.editor.editPattern(id)
    }
}

/// The chosen pattern's colours, to be changed on every shape that has it.
private struct PatternColors: View {
    let model: EditorModel
    let id: PatternID
    let tile: PatternTile
    let edit: () -> Void

    /// The colour being changed. It works from the tile as it was when picked:
    /// dragged across another of its colours, the two must not become one.
    private struct Change: Equatable {
        var index: Int
        var color: InkColor
        var before: PatternTile
        var after: PatternTile { before.replacing(before.colors[index], with: color) }
    }

    @State private var change: Change?

    private var colors: [InkColor] {
        var colors = (change?.before ?? tile).colors
        if let change { colors[change.index] = change.color }
        return colors
    }

    var body: some View {
        HStack(spacing: 8) {
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(Array(colors.enumerated()), id: \.offset) { index, color in swatch(index, color) }
                }
                .padding(3)
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            Button("Duplicate", systemImage: "plus.square.on.square") { model.duplicatePattern(id) }
                .buttonStyle(BarButtonStyle(.quiet))
                .tooltip(.duplicatePattern)
            Button("Edit tile", systemImage: "pencil", action: edit)
                .buttonStyle(BarButtonStyle(.quiet))
                .tooltip(.editTile)
        }
        .onChange(of: tile) { _, tile in
            // Undone, or changed elsewhere.
            if let change, change.after != tile { self.change = nil }
        }
        if let change {
            PaintColor(color: change.color, onEditing: { model.setInteracting($0, name: "Change Color") }) { color in
                var next = change
                next.color = color
                self.change = next
                model.editor.setPattern(id, to: next.after, name: "Change Color")
            }
        }
    }

    private func swatch(_ index: Int, _ color: InkColor) -> some View {
        let chosen = change?.index == index
        return Button {
            change = chosen ? nil : Change(index: index, color: color, before: tile)
        } label: {
            SwatchChip(fill: .color(color))
                .frame(width: 30, height: 30)
                .overlay { Circle().strokeBorder(Color.accentColor, lineWidth: 2.5).padding(-3).opacity(chosen ? 1 : 0) }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Color \(index + 1)")
        .accessibilityAddTraits(chosen ? .isSelected : [])
        .tooltip(Tip("Color \(index + 1)", Tip.patternColor.use))
    }
}

struct PatternSwatch: View {
    let tile: PatternTile

    var body: some View {
        if let image = PatternPreview.image(tile) {
            Image(decorative: image, scale: 2).resizable().background(.white)
        } else {
            Color.white
        }
    }
}

@MainActor
private enum PatternPreview {
    private static var cache: [PatternTile: CGImage] = [:]

    static func image(_ tile: PatternTile) -> CGImage? {
        if let image = cache[tile] { return image }
        // A colour being dragged makes a new tile at every step.
        if cache.count > 200 { cache.removeAll() }
        let side = 46.0
        var drawing = Drawing(size: Size2(side, side))
        let id = PatternID("preview")
        drawing.patterns[id] = tile
        // About two tiles across, so that the repeat shows.
        let scale = side / 2 / max(tile.size.width, tile.size.height, 1)
        let placement = FillTransform(start: .zero, end: .zero, transform: .scale(scale, scale))
        drawing.append(Element(content: .path(.roundedRectangle(drawing.bounds, cornerRadius: 0),
                                              Style(fill: .pattern(PatternFill(pattern: id)), fillTransform: placement))))
        let image = try? DrawingExporter().image(drawing, scale: 2)
        cache[tile] = image
        return image
    }
}

struct GradientEditor: View {
    let model: EditorModel
    let gradient: InkGradient
    @State private var selected = 0
    @State private var dragging = false

    private var index: Int { min(selected, gradient.stops.count - 1) }

    var body: some View {
        VStack(alignment: .leading, spacing: Panel.spacing) {
            PageRow(title: "Type", selection: gradient.kind, pages: [(.linear, "Linear"), (.radial, "Radial")],
                    tip: { $0 == .linear ? .gradientLinear : .gradientRadial }) { kind in
                var updated = gradient
                updated.kind = kind
                update(updated)
            }

            bar

            HStack(spacing: 8) {
                action("Delete Stop", "minus", .gradientDeleteStop) {
                    update(gradient.removingStop(at: index))
                    selected = max(0, index - 1)
                }
                .disabled(gradient.stops.count <= 2)
                action("Reverse", "arrow.left.arrow.right", .gradientReverse) { update(gradient.reversed()) }
                action("Distribute", "distribute.horizontal", .gradientDistribute) { update(gradient.distributedEvenly()) }
            }

            PaintColor(color: gradient.stops[index].color,
                       onEditing: { model.setInteracting($0, name: "Change Color") }) { color in
                var stops = gradient.stops
                stops[index].color = color
                update(gradient.replacingStops(stops))
            }
            // Each stop has its own colour to go back to.
            .id(index)

            Text("Saved Gradients")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
            GradientSwatchGrid(current: gradient) { update($0) }
        }
    }

    private func action(_ title: LocalizedStringKey, _ symbol: String, _ tip: Tip,
                        run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Image(systemName: symbol).frame(maxWidth: .infinity, minHeight: Panel.row * 0.6)
        }
        .buttonStyle(.bordered)
        .panelBorder()
        .accessibilityLabel(Text(title))
        .tooltip(tip)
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
                    .clipShape(Capsule())
                    .overlay(Capsule().strokeBorder(.primary.opacity(0.15)))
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
        .tooltip(.gradientBar)
    }
}

struct StrokeInspector: View {
    let model: EditorModel

    private enum Page: Hashable { case off, color, pattern, style }
    @State private var page = Page.color

    /// Name, the pattern applied and the one that fits the small sample.
    private static let dashes: [(name: LocalizedStringKey, pattern: [Double], sample: [CGFloat])] = [
        ("Solid", [], []), ("Dashed", [8, 4], [7, 4]), ("Long Dash", [16, 6], [13, 4]),
        ("Dotted", [0, 4], [0.1, 6]), ("Dash Dot", [12, 4, 2, 4], [10, 4, 2, 4]),
    ]

    private static let dashNames: [(name: LocalizedStringResource, pattern: [Double])] = [
        ("Solid", []), ("Dashed", [8, 4]), ("Long Dash", [16, 6]), ("Dotted", [0, 4]), ("Dash Dot", [12, 4, 2, 4]),
    ]

    var body: some View {
        let style = model.style
        let brush = style.stroke.brush
        let shown = !style.strokeVisible ? .off : brush != nil && page == .color ? .pattern : page
        VStack(alignment: .leading, spacing: Panel.spacing) {
            PageRow(title: "Stroke", selection: shown,
                    pages: [(.off, "None"), (.color, "Color"), (.pattern, "Pattern"), (.style, "Style")],
                    tip: strokeTip) {
                show($0, visible: style.strokeVisible)
            }

            if shown != .off {
                ValueSlider(title: "Width", tip: .strokeWidth, value: style.stroke.width, range: 0...100, exponent: 2,
                            onEditing: { model.setInteracting($0, name: "Change Stroke") }) {
                    model.apply(.strokeWidth($0))
                }
                if shown == .color {
                    PaintColor(color: style.stroke.color,
                               onEditing: { model.setInteracting($0, name: "Change Color") }) {
                        model.apply(.strokeColor($0))
                    }
                } else if shown == .pattern {
                    PatternPicker(model: model, current: brush?.pattern) { id in
                        var use = brush ?? PathBrush(pattern: id)
                        use.pattern = id
                        model.apply(.strokeBrush(use))
                    }
                    if let brush {
                        // Two rows where one is too narrow.
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 8) { BrushShape(model: model, brush: brush); BrushPlacing(model: model, brush: brush) }
                            VStack(alignment: .leading, spacing: 10) {
                                HStack(spacing: 8) { BrushShape(model: model, brush: brush) }
                                HStack(spacing: 8) { BrushPlacing(model: model, brush: brush) }
                            }
                        }
                    }
                } else {
                    line(style.stroke)
                }
            }
        }
    }

    private func strokeTip(_ page: Page) -> Tip {
        switch page {
        case .off: .strokeNone
        case .color: .strokeColor
        case .pattern: .strokePattern
        case .style: .strokeStyle
        }
    }

    private func show(_ new: Page, visible: Bool) {
        if new != .off { page = new }
        // As with fills, one replaces the other. Style belongs to both.
        if new == .color, model.style.stroke.brush != nil { model.apply(.strokeBrush(nil)) }
        if (new != .off) != visible { model.apply(.strokeVisible(new != .off)) }
    }

    @ViewBuilder private func line(_ stroke: LineStyle) -> some View {
        WidthProfileRow(model: model, profile: stroke.profile)
        InspectorRow("Cap") {
            ChoiceRow(choices: LineCap.allCases, selection: stroke.cap, name: capName,
                      onPick: { model.apply(.strokeCap($0)) }, tip: capTip) { CapSample(cap: $0) }
                .frame(width: Panel.choices)
        }
        .disabled(stroke.brush != nil)
        .opacity(stroke.brush != nil ? 0.35 : 1)
        let bare = stroke.profile == nil && stroke.brush == nil
        Group { plain(stroke) }
            .disabled(!bare)
            .opacity(bare ? 1 : 0.35)
    }

    /// What a line of changing width or of tiles has no room for.
    @ViewBuilder private func plain(_ stroke: LineStyle) -> some View {
        InspectorRow("Corner") {
            ChoiceRow(choices: LineJoin.allCases, selection: stroke.join, name: joinName,
                      onPick: { model.apply(.strokeJoin($0)) }, tip: joinTip) { JoinSample(join: $0) }
                .frame(width: Panel.choices)
        }
        ChoiceRow(choices: Self.dashes.map(\.pattern), selection: stroke.dash,
                  name: { pattern in Self.dashes.first { $0.pattern == pattern }?.name ?? "Custom" },
                  onPick: { model.apply(.dash($0)) },
                  tip: { pattern in
                      Tip(Self.dashNames.first { $0.pattern == pattern }?.name ?? "Custom", Tip.dashStyle.use)
                  }) { pattern in
            DashSample(pattern: Self.dashes.first { $0.pattern == pattern }?.sample ?? [])
        }
        DashEditor(dash: stroke.dash) { model.apply(.dash($0)) }
        HStack(spacing: 10) {
            ArrowPicker(title: "Start", selection: stroke.startArrow, atStart: true) { model.apply(.startArrow($0)) }
            ArrowPicker(title: "End", selection: stroke.endArrow, atStart: false) { model.apply(.endArrow($0)) }
        }
    }

    private func capTip(_ cap: LineCap) -> Tip {
        switch cap {
        case .butt: .capButt
        case .round: .capRound
        case .square: .capSquare
        }
    }

    private func joinTip(_ join: LineJoin) -> Tip {
        switch join {
        case .miter: .joinMiter
        case .round: .joinRound
        case .bevel: .joinBevel
        }
    }

    private func capName(_ cap: LineCap) -> LocalizedStringKey {
        switch cap {
        case .butt: "Butt"
        case .round: "Round"
        case .square: "Square"
        }
    }

    private func joinName(_ join: LineJoin) -> LocalizedStringKey {
        switch join {
        case .miter: "Miter"
        case .round: "Round"
        case .bevel: "Bevel"
        }
    }
}

/// A thick line between two marked points, showing how far it reaches past them.
private struct CapSample: View {
    let cap: LineCap

    var body: some View {
        let style: CGLineCap = switch cap {
        case .butt: .butt
        case .round: .round
        case .square: .square
        }
        ZStack {
            Path { path in
                path.move(to: CGPoint(x: 8, y: 8))
                path.addLine(to: CGPoint(x: 24, y: 8))
            }
            .stroke(.primary, style: StrokeStyle(lineWidth: 10, lineCap: style))
            Path { path in
                path.addEllipse(in: CGRect(x: 6, y: 6, width: 4, height: 4))
                path.addEllipse(in: CGRect(x: 22, y: 6, width: 4, height: 4))
            }
            .fill(.background)
        }
        .frame(width: 32, height: 16)
    }
}

private struct JoinSample: View {
    let join: LineJoin

    var body: some View {
        let style: CGLineJoin = switch join {
        case .miter: .miter
        case .round: .round
        case .bevel: .bevel
        }
        Path { path in
            path.move(to: CGPoint(x: 8, y: 15))
            path.addLine(to: CGPoint(x: 16, y: 6))
            path.addLine(to: CGPoint(x: 24, y: 15))
        }
        .stroke(.primary, style: StrokeStyle(lineWidth: 6, lineJoin: style))
        .frame(width: 32, height: 18)
    }
}

private struct DashSample: View {
    let pattern: [CGFloat]

    var body: some View {
        Path { path in
            path.move(to: CGPoint(x: 2, y: 2))
            path.addLine(to: CGPoint(x: 40, y: 2))
        }
        .stroke(.primary, style: StrokeStyle(lineWidth: 3, lineCap: pattern.first == 0.1 ? .round : .butt, dash: pattern))
        .frame(width: 42, height: 4)
    }
}

/// Exact dash and gap lengths, as two pairs.
private struct DashEditor: View {
    let dash: [Double]
    let onChange: ([Double]) -> Void

    var body: some View {
        HStack(spacing: 8) {
            ForEach(0..<4, id: \.self) { index in
                let title: LocalizedStringKey = index % 2 == 0 ? "Dash" : "Gap"
                VStack(spacing: 3) {
                    TextField(title, value: Binding(
                        get: { index < dash.count ? dash[index] : 0 },
                        set: { value in
                            var values = (0..<4).map { $0 < dash.count ? dash[$0] : 0 }
                            values[index] = max(0, value)
                            while values.last == 0 { values.removeLast() }
                            onChange(values)
                        }), format: .number)
                        .textFieldStyle(.plain)
                        .labelsHidden()
                        .multilineTextAlignment(.center)
                        .font(.subheadline.monospacedDigit())
                        .frame(height: Panel.row)
                        .background(.fill.tertiary, in: .control)
                        #if os(iOS)
                        .keyboardType(.numbersAndPunctuation)
                        #endif
                    Text(title)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
                .tooltip(index % 2 == 0 ? .dashLength : .gapLength)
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
        Menu {
            Button("None") { onPick(nil) }
            ForEach(ArrowheadKind.allCases, id: \.self) { kind in
                Button {
                    onPick(kind)
                } label: {
                    Label {
                        Text(verbatim: kind.rawValue.capitalized)
                    } icon: {
                        preview(kind)
                    }
                }
            }
        } label: {
            HStack(spacing: 6) {
                Text(title).foregroundStyle(.secondary)
                Spacer(minLength: 0)
                if let selection {
                    preview(selection)
                } else {
                    Text("None")
                }
            }
            .font(.subheadline)
            .foregroundStyle(.primary)
            .padding(.horizontal, Panel.row * 0.375)
            .frame(height: Panel.row + 2)
            .frame(maxWidth: .infinity)
            .background(.fill.tertiary, in: .control)
            .contentShape(.control)
        }
        .buttonStyle(.plain)
        .accessibilityValue(Text(verbatim: selection?.rawValue ?? ""))
        .tooltip(atStart ? .arrowStart : .arrowEnd)
    }

    private func preview(_ kind: ArrowheadKind) -> Image {
        Image(decorative: ArrowPreview.image(kind, atStart: atStart), scale: 2)
            .renderingMode(.template)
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
