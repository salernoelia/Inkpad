import CoreText
import InkEditing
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

struct AppearanceInspector: View {
    let model: EditorModel

    var body: some View {
        let style = model.style
        VStack(alignment: .leading, spacing: 14) {
            ValueSlider(title: "Opacity", value: style.opacity * 100, range: 0...100,
                        onEditing: { model.setInteracting($0, name: "Change Opacity") }) {
                model.apply(.opacity($0 / 100))
            }
            InspectorRow("Blend Mode") {
                Menu {
                    Picker("Blend Mode", selection: Binding(get: { style.blendMode }, set: { model.apply(.blendMode($0)) })) {
                        ForEach(InkBlendMode.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                } label: {
                    MenuPill(text: Text(style.blendMode.title))
                }
                .buttonStyle(.plain)
            }
        }
    }
}

struct ShadowInspector: View {
    let model: EditorModel

    var body: some View {
        let style = model.style
        let editing: (Bool) -> Void = { model.setInteracting($0, name: "Change Shadow") }
        VStack(alignment: .leading, spacing: 14) {
            Toggle(isOn: Binding(get: { style.shadowVisible }, set: { model.apply(.shadowVisible($0)) })) {
                Text("Shadow").font(.subheadline)
            }
            if style.shadowVisible {
                ColorWell(title: "Color", color: style.shadow.color, onEditing: editing) { model.apply(.shadowColor($0)) }
                InspectorRow("Angle") {
                    AngleDial(angle: style.shadow.angle, onEditing: editing) { model.apply(.shadowAngle($0)) }
                }
                ValueSlider(title: "Offset", value: style.shadow.offset, range: 0...100, exponent: 2, onEditing: editing) {
                    model.apply(.shadowOffset($0))
                }
                ValueSlider(title: "Blur", value: style.shadow.radius, range: 0...50, exponent: 2, onEditing: editing) {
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
        VStack(alignment: .leading, spacing: 14) {
            #if os(macOS)
            Button("Add Font", systemImage: "plus") { importing = true }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .frame(maxWidth: .infinity, alignment: .trailing)
            #endif
            Button {
                choosingFont = true
            } label: {
                HStack {
                    Text(verbatim: family)
                        .font(.custom(family, size: 20))
                        .lineLimit(1)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 16)
                .frame(height: 48)
                .background(.fill.tertiary, in: Capsule())
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Font")
            .accessibilityValue(Text(verbatim: family))
            .popover(isPresented: $choosingFont) {
                NavigationStack {
                    FontFamilyList(current: family) { chosen in
                        if let face = FontCatalog.faces(of: chosen).first { model.apply(.fontName(face.name)) }
                    }
                }
                .frame(width: 320, height: 480)
            }
            InspectorRow("Style") {
                Menu {
                    Picker("Style", selection: Binding(get: { style.fontName }, set: { model.apply(.fontName($0)) })) {
                        ForEach(faces, id: \.name) { Text(verbatim: $0.style).tag($0.name) }
                    }
                } label: {
                    MenuPill(text: Text(verbatim: faces.first { $0.name == style.fontName }?.style ?? style.fontName))
                }
                .buttonStyle(.plain)
            }
            ValueSlider(title: "Size", value: style.fontSize, range: 4...400, exponent: 2,
                        onEditing: { model.setInteracting($0, name: "Change Font Size") }) {
                model.apply(.fontSize($0))
            }
            ChoiceRow(choices: [TextAlign.left, .center, .right], selection: style.alignment, name: alignmentName,
                      onPick: { model.apply(.textAlignment($0)) }) { alignment in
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

struct ArrangeInspector: View {
    let model: EditorModel

    private func row(_ commands: [AppCommand]) -> some View {
        HStack {
            ForEach(commands) { command in
                Button {
                    command.perform(model)
                } label: {
                    Image(systemName: command.symbol).frame(maxWidth: .infinity, minHeight: 24)
                }
                .disabled(!command.isEnabled(model))
                .help(Text(command.title))
                .accessibilityLabel(Text(command.title))
            }
        }
        .buttonStyle(.bordered)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Stacking Order").font(.headline)
            row(CommandRegistry.stacking)
            Text("Align").font(.headline)
            row(Array(CommandRegistry.alignment.prefix(3)))
            row(Array(CommandRegistry.alignment.suffix(3)))
            Text("Distribute and Flip").font(.headline)
            row(CommandRegistry.distribution)
            Text("Combine").font(.headline)
            row(CommandRegistry.booleans)
        }
    }
}
