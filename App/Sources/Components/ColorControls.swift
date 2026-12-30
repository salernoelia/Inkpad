import InkModel
import SwiftUI

extension InkColor {
    var color: Color {
        let c = rgb
        return Color(.sRGB, red: c.red, green: c.green, blue: c.blue, opacity: alpha)
    }

    var platformColor: CGColor {
        let c = rgb
        return CGColor(srgbRed: c.red, green: c.green, blue: c.blue, alpha: alpha)
    }

    init?(_ cgColor: CGColor) {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let converted = cgColor.converted(to: space, intent: .defaultIntent, options: nil),
              let c = converted.components, c.count >= 4 else { return nil }
        self.init(red: Double(c[0]), green: Double(c[1]), blue: Double(c[2]), alpha: Double(c[3]))
    }
}

/// A hue ring around a disc of its shades, with opacity, hex and the colours
/// used lately and kept.
struct ColorPanel: View {
    let color: InkColor
    /// True while a knob is held, so that one drag is one undo step.
    let onEditing: (Bool) -> Void
    let onChange: (InkColor) -> Void

    private enum Zone { case ring, shades, opacity }

    /// What it was when the panel appeared, to go back to.
    @State private var original: InkColor?
    @State private var zone: Zone?
    /// The last colour of the drag in progress.
    @State private var latest: InkColor?
    @State private var hex = ""
    @FocusState private var typing: Bool
    private var store = SwatchStore.shared

    init(color: InkColor, onEditing: @escaping (Bool) -> Void = { _ in }, onChange: @escaping (InkColor) -> Void) {
        self.color = color
        self.onEditing = onEditing
        self.onChange = onChange
    }

    var body: some View {
        VStack(spacing: 14) {
            wheel
                .frame(width: 232, height: 232)
                .frame(maxWidth: .infinity)
            opacity
            values
            if !store.recents.isEmpty {
                section("Recent") {
                    SwatchRow(colors: store.recents, current: color) { pick($0) }
                }
            }
            section("Palette") {
                SwatchGrid(current: color) { pick($0) }
            }
        }
        .onAppear {
            original = color
            hex = color.hexString
        }
        .onChange(of: color) { _, new in
            if !typing { hex = new.hexString }
        }
        .onChange(of: typing) { _, typing in
            if !typing { hex = color.hexString }
        }
    }

    private func section(_ title: LocalizedStringKey, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
            content()
        }
    }

    private func pick(_ color: InkColor) {
        typing = false
        onChange(color)
        store.used(color)
    }

    private func move(to new: InkColor) {
        typing = false
        latest = new
        onChange(new)
    }

    private func release() {
        zone = nil
        onEditing(false)
        if let latest { store.used(latest) }
        latest = nil
    }

    // MARK: Wheel

    private static let ringWidth = 24.0
    /// Clockwise from the right, so that hue climbs the other way round.
    private static let hues = (0...24).map { Color(hue: 1 - Double($0) / 24, saturation: 1, brightness: 1) }

    private var wheel: some View {
        GeometryReader { space in
            let side = min(space.size.width, space.size.height)
            let middle = side / 2
            let ring = Self.ringWidth
            let radius = middle - ring - 10
            let angle = -color.hue * 2 * .pi
            let shade = color.shadePoint
            ZStack {
                Circle()
                    .strokeBorder(AngularGradient(colors: Self.hues, center: .center), lineWidth: ring)
                Image(decorative: ShadeDisc.image(hue: color.hue), scale: 1)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: radius * 2, height: radius * 2)
                    .clipShape(Circle())
                Knob(color: Color(hue: color.hue, saturation: 1, brightness: 1), size: ring + 6)
                    .position(x: middle + cos(angle) * (middle - ring / 2), y: middle + sin(angle) * (middle - ring / 2))
                Knob(color: color.withAlpha(1).color, size: 24)
                    .position(x: middle + shade.x * radius, y: middle + shade.y * radius)
            }
            .frame(width: side, height: side)
            .contentShape(Circle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { drag in
                    let x = drag.location.x - middle, y = drag.location.y - middle
                    if zone == nil {
                        let start = hypot(drag.startLocation.x - middle, drag.startLocation.y - middle)
                        zone = start > radius + 5 ? .ring : .shades
                        onEditing(true)
                    }
                    if zone == .ring {
                        let turn = -atan2(y, x) / (2 * .pi)
                        var new = color
                        new.hue = turn < 0 ? turn + 1 : turn
                        move(to: new)
                    } else {
                        move(to: InkColor(hue: color.hue, shadeX: x / radius, shadeY: y / radius, alpha: color.alpha))
                    }
                }
                .onEnded { _ in release() })
        }
        .tooltip(.colorWheel)
        .accessibilityElement()
        .accessibilityLabel("Color wheel")
        .accessibilityValue(Text(verbatim: color.hexString))
        .accessibilityAdjustableAction { direction in
            var new = color
            new.hue = (color.hue + (direction == .increment ? 1.0 : 23) / 24).truncatingRemainder(dividingBy: 1)
            onChange(new)
        }
    }

    // MARK: Opacity and hex

    private var opacity: some View {
        GeometryReader { space in
            let height = space.size.height
            let travel = max(1, space.size.width - height)
            ZStack(alignment: .leading) {
                Checkerboard()
                LinearGradient(colors: [color.withAlpha(0).color, color.withAlpha(1).color],
                               startPoint: .leading, endPoint: .trailing)
                Knob(color: color.color, size: height - 4)
                    .offset(x: 2 + color.alpha * travel)
            }
            .clipShape(Capsule())
            .overlay(Capsule().strokeBorder(.primary.opacity(0.1)))
            .contentShape(Capsule())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { drag in
                    if zone == nil {
                        zone = .opacity
                        onEditing(true)
                    }
                    move(to: color.withAlpha((drag.location.x - height / 2) / travel))
                }
                .onEnded { _ in release() })
        }
        .frame(height: 28)
        .tooltip(.colorOpacity)
        .accessibilityElement()
        .accessibilityLabel("Opacity")
        .accessibilityValue(Text(color.alpha, format: .percent.precision(.fractionLength(0))))
        .accessibilityAdjustableAction { direction in
            onChange(color.withAlpha(color.alpha + (direction == .increment ? 0.1 : -0.1)))
        }
    }

    /// Before and now on one side, the code for now on the other.
    private var values: some View {
        HStack(spacing: 10) {
            HStack(spacing: 0) {
                Button {
                    if let original { onChange(original) }
                } label: {
                    (original ?? color).color.frame(width: 36, height: 32)
                }
                .accessibilityLabel("Back to the previous color")
                .tooltip(.previousColor)
                color.color.frame(width: 36, height: 32)
                    .accessibilityHidden(true)
            }
            .buttonStyle(.plain)
            .background { Checkerboard() }
            .clipShape(Capsule())
            .overlay(Capsule().strokeBorder(.primary.opacity(0.12)))
            Spacer()
            Text(color.alpha, format: .percent.precision(.fractionLength(0)))
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField("Hex", text: $hex)
                .focused($typing)
                .textFieldStyle(.plain)
                .autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.never)
                #endif
                .multilineTextAlignment(.center)
                .font(.subheadline.monospaced())
                .frame(width: 92, height: 32)
                .background(.fill.tertiary, in: Capsule())
                .tooltip(.hexColor)
                .onSubmit {
                    if let typed = InkColor(hex: hex, alpha: color.alpha) { pick(typed) }
                    typing = false
                    hex = InkColor(hex: hex)?.hexString ?? color.hexString
                }
        }
    }
}

/// The colour panel in place where there is room, behind a well on the desktop.
struct PaintColor: View {
    let color: InkColor
    let onEditing: (Bool) -> Void
    let onChange: (InkColor) -> Void

    var body: some View {
        #if os(macOS)
        ColorWell(title: "Color", color: color, onEditing: onEditing, onChange: onChange)
        #else
        ColorPanel(color: color, onEditing: onEditing, onChange: onChange)
        #endif
    }
}

/// A round sample that opens the colour panel.
struct ColorWell: View {
    let title: LocalizedStringKey
    var tip: Tip?
    let color: InkColor
    let onEditing: (Bool) -> Void
    let onChange: (InkColor) -> Void
    @State private var shown = false

    var body: some View {
        InspectorRow(title) {
            Button {
                shown.toggle()
            } label: {
                #if os(iOS)
                SwatchChip(fill: .color(color)).frame(width: 30, height: 30)
                #else
                ZStack {
                    Checkerboard()
                    color.color
                }
                .frame(width: 46, height: 20)
                .clipShape(.control)
                .overlay { AnyShape.control.stroke(.primary.opacity(0.2)) }
                .contentShape(.control)
                #endif
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(title))
            .tooltip(tip)
            .popover(isPresented: $shown) {
                ColorPanel(color: color, onEditing: onEditing, onChange: onChange)
                    .padding()
                    .frame(width: 300)
                    .presentationCompactAdaptation(.popover)
            }
        }
    }
}

/// A title on the left, its control on the right.
struct InspectorRow<Content: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder let content: Content

    init(_ title: LocalizedStringKey, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        HStack {
            Text(title).font(Panel.label)
            Spacer(minLength: 8)
            content
        }
        .frame(minHeight: Panel.row)
    }
}

/// How the controls of the panels look: capsules to touch, and on the Mac the size and corners of
/// the system's own.
enum Panel {
    #if os(iOS)
    static let row = 32.0, choice = 30.0, spacing = 14.0, choices = 210.0, tile = 46.0
    #else
    static let row = 22.0, choice = 20.0, spacing = 11.0, choices = 150.0, tile = 34.0
    #endif
}

extension Panel {
    #if os(iOS)
    static let title = Font.subheadline, label = Font.subheadline
    #else
    static let title = Font.system(size: 12, weight: .semibold), label = Font.system(size: 12)
    #endif
}

extension View {
    /// The Mac's switches are too large for a panel.
    func panelSwitch() -> some View {
        #if os(iOS)
        self
        #else
        toggleStyle(PanelSwitch())
        #endif
    }

    func panelBorder() -> some View {
        #if os(iOS)
        buttonBorderShape(.capsule)
        #else
        buttonBorderShape(.roundedRectangle).controlSize(.small)
        #endif
    }
}

extension Shape where Self == AnyShape {
    static var control: AnyShape {
        #if os(iOS)
        AnyShape(.capsule)
        #else
        AnyShape(.rect(cornerRadius: 6))
        #endif
    }
}

#if os(macOS)
private struct PanelSwitch: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack {
            configuration.label
            Spacer()
            Toggle(isOn: configuration.$isOn) { configuration.label }
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
        }
    }
}
#endif

/// The capsule a menu is opened from.
struct MenuPill: View {
    let text: Text

    var body: some View {
        HStack(spacing: 6) {
            text.lineLimit(1)
            Image(systemName: "chevron.up.chevron.down")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
        }
        .font(Panel.label)
        .padding(.horizontal, Panel.row * 0.375)
        .frame(height: Panel.row)
        .background(.fill.tertiary, in: .control)
        .contentShape(.control)
    }
}

/// The pages of a panel. The Mac's own segmented control is too wide for a slim one.
struct PageRow<Value: Hashable>: View {
    let title: LocalizedStringKey
    let selection: Value
    let pages: [(value: Value, name: LocalizedStringKey)]
    var tip: (Value) -> Tip? = { _ in nil }
    let onPick: (Value) -> Void

    var body: some View {
        #if os(iOS)
        Picker(title, selection: Binding(get: { selection }, set: onPick)) {
            ForEach(pages, id: \.value) { Text($0.name).tag($0.value) }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        #else
        ChoiceRow(choices: pages.map(\.value), selection: selection, name: name, onPick: onPick, tip: tip) { value in
            Text(name(value))
                .font(.system(size: 11.5, weight: value == selection ? .semibold : .regular))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
        #endif
    }

    private func name(_ value: Value) -> LocalizedStringKey {
        pages.first { $0.value == value }?.name ?? ""
    }
}

/// A segmented control for drawn labels: a capsule with the chosen one raised.
struct ChoiceRow<Value: Hashable, Label: View>: View {
    let choices: [Value]
    let selection: Value
    let name: (Value) -> LocalizedStringKey
    let onPick: (Value) -> Void
    var tip: (Value) -> Tip? = { _ in nil }
    @ViewBuilder let label: (Value) -> Label
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: 2) {
            ForEach(choices, id: \.self) { value in
                Button {
                    onPick(value)
                } label: {
                    label(value)
                        .frame(maxWidth: .infinity)
                        .frame(height: Panel.choice)
                        .background {
                            if value == selection {
                                AnyShape.control
                                    .fill(Color.white.opacity(scheme == .dark ? 0.22 : 1))
                                    .shadow(color: .black.opacity(0.14), radius: 3, y: 1)
                            }
                        }
                        .contentShape(.control)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(name(value)))
                .accessibilityAddTraits(value == selection ? .isSelected : [])
                .tooltip(tip(value))
            }
        }
        .padding(2)
        .background(.fill.tertiary, in: .control)
    }
}

/// The disc of one hue, drawn once per hue and kept.
@MainActor
private enum ShadeDisc {
    private static let size = 160
    private static var cache: [Int: CGImage] = [:]

    static func image(hue: Double) -> CGImage {
        let step = Int((hue * 360).rounded()) % 360
        if let image = cache[step] { return image }
        var pixels = [UInt8](repeating: 255, count: size * size * 4)
        for row in 0..<size {
            for column in 0..<size {
                let color = InkColor(hue: Double(step) / 360,
                                     shadeX: (Double(column) + 0.5) / Double(size) * 2 - 1,
                                     shadeY: (Double(row) + 0.5) / Double(size) * 2 - 1).rgb
                let at = (row * size + column) * 4
                pixels[at] = UInt8((color.red * 255).rounded())
                pixels[at + 1] = UInt8((color.green * 255).rounded())
                pixels[at + 2] = UInt8((color.blue * 255).rounded())
            }
        }
        let image = CGImage(width: size, height: size, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: size * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                            provider: CGDataProvider(data: Data(pixels) as CFData)!,
                            decode: nil, shouldInterpolate: true, intent: .defaultIntent)!
        cache[step] = image
        return image
    }
}

/// The handle on the ring, the disc and the tracks.
struct Knob: View {
    let color: Color
    let size: Double

    var body: some View {
        Circle()
            .fill(color)
            .overlay(Circle().strokeBorder(.white, lineWidth: 3))
            .frame(width: size, height: size)
            .shadow(color: .black.opacity(0.35), radius: 3, y: 1)
    }
}

/// Behind anything that can be seen through.
struct Checkerboard: View {
    var body: some View {
        Canvas { context, size in
            let cell = 7.0
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.white))
            for row in 0..<Int((size.height / cell).rounded(.up)) {
                for column in 0..<Int((size.width / cell).rounded(.up)) where (row + column) % 2 == 0 {
                    context.fill(Path(CGRect(x: Double(column) * cell, y: Double(row) * cell, width: cell, height: cell)),
                                 with: .color(.gray.opacity(0.3)))
                }
            }
        }
    }
}

/// Colours kept across documents.
@MainActor
@Observable
final class SwatchStore {
    static let shared = SwatchStore()

    private static let key = "swatches"
    private(set) var swatches: [InkColor]
    private static let recentKey = "recentColors"
    private(set) var recents: [InkColor]
    private static let gradientKey = "gradientSwatches"
    private(set) var gradients: [InkGradient]

    private static let initial: [InkColor] = [
        .black, InkColor(white: 0.35), InkColor(white: 0.65), .white,
        InkColor(red: 1, green: 0.23, blue: 0.19), InkColor(red: 1, green: 0.58, blue: 0),
        InkColor(red: 1, green: 0.8, blue: 0), InkColor(red: 0.2, green: 0.78, blue: 0.35),
        InkColor(red: 0, green: 0.48, blue: 1), InkColor(red: 0.35, green: 0.34, blue: 0.84),
        InkColor(red: 0.69, green: 0.32, blue: 0.87), InkColor(red: 1, green: 0.18, blue: 0.33),
    ]

    private init() {
        recents = UserDefaults.standard.data(forKey: Self.recentKey)
            .flatMap { try? JSONDecoder().decode([InkColor].self, from: $0) } ?? []
        gradients = UserDefaults.standard.data(forKey: Self.gradientKey)
            .flatMap { try? JSONDecoder().decode([InkGradient].self, from: $0) } ?? []
        if let data = UserDefaults.standard.data(forKey: Self.key),
           let stored = try? JSONDecoder().decode([InkColor].self, from: data) {
            swatches = stored
        } else {
            swatches = Self.initial
        }
    }

    private func save() {
        UserDefaults.standard.set(try? JSONEncoder().encode(swatches), forKey: Self.key)
        UserDefaults.standard.set(try? JSONEncoder().encode(gradients), forKey: Self.gradientKey)
    }

    /// Keeps the last row's worth of colours, newest first.
    func used(_ color: InkColor) {
        recents.removeAll { $0.hexString == color.hexString && abs($0.alpha - color.alpha) < 0.01 }
        recents.insert(color, at: 0)
        recents = Array(recents.prefix(SwatchRow.columns))
        UserDefaults.standard.set(try? JSONEncoder().encode(recents), forKey: Self.recentKey)
    }

    func add(_ gradient: InkGradient) {
        guard !gradients.contains(gradient) else { return }
        gradients.append(gradient)
        save()
    }

    func remove(_ gradient: InkGradient) {
        gradients.removeAll { $0 == gradient }
        save()
    }

    func add(_ color: InkColor) {
        guard !swatches.contains(color) else { return }
        swatches.append(color)
        save()
    }

    func remove(_ color: InkColor) {
        swatches.removeAll { $0 == color }
        save()
    }
}

/// One swatch that can be tapped, ringed while it is the colour in use.
private struct SwatchButton: View {
    let fill: Fill
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            SwatchChip(fill: fill)
                .padding(selected ? 3.5 : 0)
                .overlay { if selected { Circle().strokeBorder(Color.accentColor, lineWidth: 2) } }
                .aspectRatio(1, contentMode: .fit)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct AddButton: View {
    let label: LocalizedStringKey
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Circle()
                .fill(.fill.tertiary)
                .overlay { Image(systemName: "plus").font(.footnote.weight(.semibold)) }
                .aspectRatio(1, contentMode: .fit)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

private extension Array where Element == GridItem {
    static var swatches: [GridItem] { Array(repeating: GridItem(.flexible(), spacing: 6), count: SwatchRow.columns) }
}

/// A single line of colours.
struct SwatchRow: View {
    static let columns = 8

    let colors: [InkColor]
    let current: InkColor?
    let onPick: (InkColor) -> Void

    var body: some View {
        LazyVGrid(columns: .swatches, spacing: 6) {
            ForEach(colors, id: \.self) { color in
                SwatchButton(fill: .color(color), selected: color == current) { onPick(color) }
                    .accessibilityLabel(Text("Swatch \(color.hexString)"))
                    .tooltip(Tip("Swatch \(color.hexString)", Tip.swatch.use))
            }
        }
    }
}

/// The kept colours, with a button to keep the current one.
struct SwatchGrid: View {
    let current: InkColor?
    let onPick: (InkColor) -> Void
    private var store = SwatchStore.shared

    init(current: InkColor?, onPick: @escaping (InkColor) -> Void) {
        self.current = current
        self.onPick = onPick
    }

    var body: some View {
        LazyVGrid(columns: .swatches, spacing: 6) {
            ForEach(store.swatches, id: \.self) { swatch in
                SwatchButton(fill: .color(swatch), selected: swatch == current) { onPick(swatch) }
                    .accessibilityLabel(Text("Swatch \(swatch.hexString)"))
                    .tooltip(Tip("Swatch \(swatch.hexString)", Tip.savedSwatch.use))
                    .contextMenu {
                        Button("Remove Swatch", role: .destructive) { store.remove(swatch) }
                    }
            }
            if let current {
                AddButton(label: "Add Swatch") { store.add(current) }
                    .tooltip(.addSwatch)
            }
        }
    }
}

/// Saved gradients, with a button to keep the current one.
struct GradientSwatchGrid: View {
    let current: InkGradient
    let onPick: (InkGradient) -> Void
    private var store = SwatchStore.shared

    init(current: InkGradient, onPick: @escaping (InkGradient) -> Void) {
        self.current = current
        self.onPick = onPick
    }

    var body: some View {
        LazyVGrid(columns: .swatches, spacing: 6) {
            ForEach(store.gradients, id: \.self) { gradient in
                SwatchButton(fill: .gradient(gradient), selected: gradient == current) { onPick(gradient) }
                    .accessibilityLabel("Saved gradient")
                    .tooltip(.savedGradient)
                    .contextMenu {
                        Button("Remove Swatch", role: .destructive) { store.remove(gradient) }
                    }
            }
            AddButton(label: "Save Gradient") { store.add(current) }
                .tooltip(.saveGradient)
        }
    }
}

/// A round preview of a fill, with a checkerboard behind translucent paint.
struct SwatchChip: View {
    let fill: Fill?
    var tile: PatternTile?

    var body: some View {
        Checkerboard()
            .overlay { paint }
            .clipShape(Circle())
            .overlay(Circle().strokeBorder(.primary.opacity(0.18)))
    }

    @ViewBuilder private var paint: some View {
        switch fill {
        case .color(let color):
            color.color
        case .gradient(let gradient):
            let stops = gradient.stops.map { Gradient.Stop(color: $0.color.color, location: $0.ratio) }
            if gradient.kind == .linear {
                LinearGradient(stops: stops, startPoint: .leading, endPoint: .trailing)
            } else {
                RadialGradient(stops: stops, center: .center, startRadius: 0, endRadius: 20)
            }
        case .pattern:
            if let tile {
                PatternSwatch(tile: tile)
            } else {
                Color.gray.opacity(0.3)
            }
        case nil:
            // The conventional "none" slash.
            GeometryReader { geometry in
                Path { path in
                    path.move(to: CGPoint(x: 0, y: geometry.size.height))
                    path.addLine(to: CGPoint(x: geometry.size.width, y: 0))
                }
                .stroke(.red, lineWidth: 2)
            }
        }
    }
}
