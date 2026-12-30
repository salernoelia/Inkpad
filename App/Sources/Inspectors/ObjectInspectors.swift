import CoreText
import InkEditing
import InkGeometry
import InkModel
import SwiftUI

extension InkBlendMode {
    var title: LocalizedStringResource {
        switch self {
        case .normal: "Normal"
        case .multiply: "Multiply"
        case .screen: "Screen"
        case .overlay: "Overlay"
        case .darken: "Darken"
        case .lighten: "Lighten"
        case .colorDodge: "Color Dodge"
        case .colorBurn: "Color Burn"
        case .softLight: "Soft Light"
        case .hardLight: "Hard Light"
        case .difference: "Difference"
        case .exclusion: "Exclusion"
        case .hue: "Hue"
        case .saturation: "Saturation"
        case .color: "Color"
        case .luminosity: "Luminosity"
        }
    }
}

struct BlendModeMenu: View {
    let mode: InkBlendMode
    var tip = Tip.blendMode
    let onPick: (InkBlendMode) -> Void

    var body: some View {
        Menu {
            Picker("Blend Mode", selection: Binding(get: { mode }, set: onPick)) {
                ForEach(InkBlendMode.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            #if os(macOS)
            .pickerStyle(.inline)
            .labelsHidden()
            #endif
        } label: {
            MenuPill(text: Text(mode.title))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Blend Mode")
        .tooltip(tip)
    }
}

struct AppearanceInspector: View {
    let model: EditorModel

    var body: some View {
        let style = model.style
        VStack(alignment: .leading, spacing: Panel.spacing) {
            ValueSlider(title: "Opacity", tip: .opacity, value: style.opacity * 100, range: 0...100,
                        onEditing: { model.setInteracting($0, name: "Change Opacity") }) {
                model.apply(.opacity($0 / 100))
            }
            InspectorRow("Blend Mode") {
                BlendModeMenu(mode: style.blendMode) { model.apply(.blendMode($0)) }
            }
        }
    }
}

struct ShadowInspector: View {
    let model: EditorModel

    var body: some View {
        let style = model.style
        let editing: (Bool) -> Void = { model.setInteracting($0, name: "Change Shadow") }
        VStack(alignment: .leading, spacing: Panel.spacing) {
            Toggle(isOn: Binding(get: { style.shadowVisible }, set: { model.apply(.shadowVisible($0)) })) {
                Text("Shadow").font(Panel.title)
            }
            .panelSwitch()
            .tooltip(.shadow)
            if style.shadowVisible {
                ColorWell(title: "Color", tip: .shadowColor, color: style.shadow.color, onEditing: editing) { model.apply(.shadowColor($0)) }
                InspectorRow("Angle") {
                    AngleDial(angle: style.shadow.angle, onEditing: editing) { model.apply(.shadowAngle($0)) }
                        .tooltip(.shadowAngle)
                }
                ValueSlider(title: "Offset", tip: .shadowOffset, value: style.shadow.offset, range: 0...100, exponent: 2, onEditing: editing) {
                    model.apply(.shadowOffset($0))
                }
                ValueSlider(title: "Blur", tip: .shadowBlur, value: style.shadow.radius, range: 0...50, exponent: 2, onEditing: editing) {
                    model.apply(.shadowRadius($0))
                }
            }
        }
    }
}

/// Installed font families and their faces.
enum FontCatalog {
    static func families() -> [String] {
        (CTFontManagerCopyAvailableFontFamilyNames() as! [String]).filter { !$0.hasPrefix(".") }.sorted {
            $0.localizedStandardCompare($1) == .orderedAscending
        }
    }

    /// PostScript names and style names of one family.
    static func faces(of family: String) -> [(name: String, style: String)] {
        let attributes = [kCTFontFamilyNameAttribute: family] as CFDictionary
        let query = CTFontDescriptorCreateWithAttributes(attributes)
        let matches = CTFontDescriptorCreateMatchingFontDescriptors(query, nil) as? [CTFontDescriptor] ?? []
        return matches.compactMap { descriptor in
            guard let name = CTFontDescriptorCopyAttribute(descriptor, kCTFontNameAttribute) as? String else { return nil }
            let style = CTFontDescriptorCopyAttribute(descriptor, kCTFontStyleNameAttribute) as? String ?? name
            return (name, style)
        }
    }

    static func family(of postScriptName: String) -> String {
        CTFontCopyFamilyName(CTFontCreateWithName(postScriptName as CFString, 12, nil)) as String
    }
}

struct TextInspector: View {
    let model: EditorModel
    @State private var choosingFont = false
    @State private var importing = false

    private func alignmentName(_ alignment: TextAlign) -> LocalizedStringKey {
        switch alignment {
        case .left: "Left"
        case .center: "Center"
        default: "Right"
        }
    }

    var body: some View {
        let style = model.style
        let family = FontCatalog.family(of: style.fontName)
        let faces = FontCatalog.faces(of: family)
        VStack(alignment: .leading, spacing: Panel.spacing) {
            Button {
                choosingFont = true
            } label: {
                HStack {
                    Text(verbatim: family)
                        .font(.custom(family, size: Panel.row * 0.625))
                        .lineLimit(1)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, Panel.row / 2)
                .frame(height: Panel.row * 1.5)
                .background(.fill.tertiary, in: .control)
                .contentShape(.control)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Font")
            .accessibilityValue(Text(verbatim: family))
            .tooltip(.font)
            .popover(isPresented: $choosingFont) {
                NavigationStack {
                    FontFamilyList(current: family) { chosen in
                        if let face = FontCatalog.faces(of: chosen).first { model.apply(.fontName(face.name)) }
                    }
                }
                .frame(width: 320, height: 480)
            }
            #if os(macOS)
            .contextMenu { Button("Add Font", systemImage: "plus") { importing = true } }
            #endif
            InspectorRow("Style") {
                Menu {
                    Picker("Style", selection: Binding(get: { style.fontName }, set: { model.apply(.fontName($0)) })) {
                        ForEach(faces, id: \.name) { Text(verbatim: $0.style).tag($0.name) }
                    }
                } label: {
                    MenuPill(text: Text(verbatim: faces.first { $0.name == style.fontName }?.style ?? style.fontName))
                }
                .buttonStyle(.plain)
                .tooltip(.fontStyle)
            }
            ValueSlider(title: "Size", tip: .fontSize, value: style.fontSize, range: 4...400, exponent: 2,
                        onEditing: { model.setInteracting($0, name: "Change Font Size") }) {
                model.apply(.fontSize($0))
            }
            ChoiceRow(choices: [TextAlign.left, .center, .right], selection: style.alignment, name: alignmentName,
                      onPick: { model.apply(.textAlignment($0)) },
                      tip: { $0 == .left ? .textLeft : $0 == .center ? .textCenter : .textRight }) { alignment in
                Image(systemName: alignment == .left ? "text.alignleft"
                                : alignment == .center ? "text.aligncenter" : "text.alignright")
            }
        }
        #if os(iOS)
        .toolbar {
            Button("Add Font", systemImage: "plus") { importing = true }
        }
        #endif
        .fileImporter(isPresented: $importing, allowedContentTypes: [.font], allowsMultipleSelection: true) { result in
            guard case .success(let urls) = result else { return }
            for url in urls {
                if let error = FontLibrary.install(url) { model.errorMessage = error }
            }
            EffectCache.shared.invalidate()
            model.canvas.refresh()
        }
    }
}

private struct FontFamilyList: View {
    let current: String
    let onPick: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var families: [String] = []

    var body: some View {
        List(families.filter { search.isEmpty || $0.localizedStandardContains(search) }, id: \.self) { family in
            Button {
                onPick(family)
                dismiss()
            } label: {
                HStack {
                    Text(verbatim: family).font(.custom(family, size: 17))
                    Spacer()
                    if family == current { Image(systemName: "checkmark") }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .searchable(text: $search)
        .navigationTitle("Font")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        .hidingDocumentBackButton()
        #endif
        .task { families = FontCatalog.families() }
    }
}

#if os(macOS)
extension View {
    /// A number on the same quiet ground as the menus, ringed while it is typed in.
    func numberField(focused: Bool) -> some View {
        textFieldStyle(.plain)
            .font(Panel.label.monospacedDigit())
            .multilineTextAlignment(.trailing)
            .padding(.horizontal, 7)
            .frame(maxWidth: .infinity)
            .frame(height: Panel.row)
            .background(.fill.tertiary, in: .control)
            .overlay { AnyShape.control.stroke(Color.accentColor, lineWidth: focused ? 1.5 : 0) }
    }
}

/// Where the selection is and how large, in the units of the document.
struct FrameInspector: View {
    let model: EditorModel

    var body: some View {
        if let frame = model.observe({ $0.selectionBounds }) {
            let unit = model.observe { $0.drawing.settings.units }
            Grid(horizontalSpacing: 12, verticalSpacing: 8) {
                GridRow {
                    field("X", .frameX, frame.minX, unit) { set(frame, x: $0) }
                    field("Y", .frameY, frame.minY, unit) { set(frame, y: $0) }
                }
                GridRow {
                    field("W", .frameW, frame.width, unit) { set(frame, width: $0) }
                    field("H", .frameH, frame.height, unit) { set(frame, height: $0) }
                }
            }
        }
    }

    private func set(_ frame: Rect, x: Double? = nil, y: Double? = nil, width: Double? = nil, height: Double? = nil) {
        model.editor.setSelectionFrame(Rect(x: x ?? frame.minX, y: y ?? frame.minY,
                                            width: width ?? frame.width, height: height ?? frame.height))
    }

    private func field(_ title: LocalizedStringKey, _ tip: Tip, _ points: Double, _ unit: DocumentUnit,
                       set: @escaping (Double) -> Void) -> some View {
        HStack(spacing: 6) {
            Text(title).foregroundStyle(.secondary).frame(width: 12)
            LengthField(title: title, value: points / unit.pointsPerUnit) { set($0 * unit.pointsPerUnit) }
        }
        .font(Panel.label)
        .lineLimit(1)
        .tooltip(Tip("\(String(localized: tip.name)) (\(unit.abbreviation))", tip.use))
    }
}

/// Takes what was typed when the typing is done, as every digit on the way would move things.
private struct LengthField: View {
    let title: LocalizedStringKey
    let value: Double
    let set: (Double) -> Void
    @State private var typed: Double?
    @FocusState private var isFocused: Bool

    var body: some View {
        TextField(title, value: Binding(get: { typed ?? value }, set: { typed = $0 }),
                  format: .number.precision(.fractionLength(0...2)))
            .labelsHidden()
            .focused($isFocused)
            .numberField(focused: isFocused)
            .onSubmit(commit)
            .onChange(of: isFocused) { if !isFocused { commit() } }
    }

    private func commit() {
        guard let typed else { return }
        self.typed = nil
        // The field rounds what it shows, and handing that back is no change.
        if abs(typed - value) > 0.005 { set(typed) }
    }
}

/// Stacking, turning over and lining up, one row each for what the selection allows.
struct ArrangeInspector: View {
    let model: EditorModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            row("Order", CommandRegistry.stacking)
            row("Flip", Array(CommandRegistry.distribution.suffix(2)))
            row("Align", CommandRegistry.alignment)
            row("Distribute", Array(CommandRegistry.distribution.prefix(2)))
            row("Combine", CommandRegistry.booleans)
        }
    }

    @ViewBuilder private func row(_ title: LocalizedStringKey, _ commands: [AppCommand]) -> some View {
        if commands.contains(where: { $0.isEnabled(model) }) {
            InspectorRow(title) { buttons(commands) }
        }
    }

    private func buttons(_ commands: [AppCommand]) -> some View {
        HStack(spacing: 0) {
            ForEach(commands) { command in
                Button {
                    command.perform(model)
                } label: {
                    Image(systemName: command.symbol).font(.system(size: 13)).frame(width: 27, height: Panel.row)
                }
                .buttonStyle(HoverButtonStyle(cornerRadius: 5))
                .disabled(!command.isEnabled(model))
                .accessibilityLabel(Text(command.title))
                .tooltip(command.tip)
            }
        }
        // The last icon, not the room around it, lines up with the fields.
        .padding(.trailing, -6)
    }
}
#endif
