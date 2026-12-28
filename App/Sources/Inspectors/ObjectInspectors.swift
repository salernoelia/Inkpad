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
        VStack(alignment: .leading, spacing: 12) {
            ValueSlider(title: "Opacity", value: style.opacity * 100, range: 0...100,
                        onEditing: { model.setInteracting($0, name: "Change Opacity") }) {
                model.apply(.opacity($0 / 100))
            }
            Picker("Blend Mode", selection: Binding(get: { style.blendMode }, set: { model.apply(.blendMode($0)) })) {
                ForEach(InkBlendMode.allCases, id: \.self) { Text($0.title).tag($0) }
            }
        }
    }
}

struct ShadowInspector: View {
    let model: EditorModel

    var body: some View {
        let style = model.style
        let editing: (Bool) -> Void = { model.setInteracting($0, name: "Change Shadow") }
        VStack(alignment: .leading, spacing: 12) {
            Toggle("Shadow", isOn: Binding(get: { style.shadowVisible }, set: { model.apply(.shadowVisible($0)) }))
            Group {
                InkColorPicker(title: "Color", color: style.shadow.color) { model.applyContinuously(.shadowColor($0)) }
                HStack {
                    Text("Angle")
                    Spacer()
                    AngleDial(angle: style.shadow.angle, onEditing: editing) { model.apply(.shadowAngle($0)) }
                }
                ValueSlider(title: "Offset", value: style.shadow.offset, range: 0...100, exponent: 2, onEditing: editing) {
                    model.apply(.shadowOffset($0))
                }
                ValueSlider(title: "Blur", value: style.shadow.radius, range: 0...50, exponent: 2, onEditing: editing) {
                    model.apply(.shadowRadius($0))
                }
            }
            .disabled(!style.shadowVisible)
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
    @State private var importing = false

    var body: some View {
        let style = model.style
        let family = FontCatalog.family(of: style.fontName)
        let faces = FontCatalog.faces(of: family)
        VStack(alignment: .leading, spacing: 12) {
            NavigationLink {
                FontFamilyList(current: family) { chosen in
                    if let face = FontCatalog.faces(of: chosen).first { model.apply(.fontName(face.name)) }
                }
            } label: {
                LabeledContent("Font", value: family)
            }
            Picker("Style", selection: Binding(get: { style.fontName }, set: { model.apply(.fontName($0)) })) {
                ForEach(faces, id: \.name) { Text(verbatim: $0.style).tag($0.name) }
                if !faces.contains(where: { $0.name == style.fontName }) {
                    Text(verbatim: style.fontName).tag(style.fontName)
                }
            }
            ValueSlider(title: "Size", value: style.fontSize, range: 4...400, exponent: 2,
                        onEditing: { model.setInteracting($0, name: "Change Font Size") }) {
                model.apply(.fontSize($0))
            }
            Picker("Alignment", selection: Binding(get: { style.alignment }, set: { model.apply(.textAlignment($0)) })) {
                Image(systemName: "text.alignleft").tag(TextAlign.left).accessibilityLabel("Left")
                Image(systemName: "text.aligncenter").tag(TextAlign.center).accessibilityLabel("Center")
                Image(systemName: "text.alignright").tag(TextAlign.right).accessibilityLabel("Right")
            }
            .pickerStyle(.segmented)
            Button("Import Font…", systemImage: "square.and.arrow.down") { importing = true }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.font], allowsMultipleSelection: true) { result in
            guard case .success(let urls) = result else { return }
            for url in urls {
                if let error = FontLibrary.install(url) { model.errorMessage = error }
            }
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
        .task { families = FontCatalog.families() }
        .frame(minHeight: 320)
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
