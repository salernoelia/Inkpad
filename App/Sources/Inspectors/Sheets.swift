import InkEditing
import InkGeometry
import InkModel
import SwiftUI

/// Live hue, saturation and brightness, or colour balance, for the selection.
struct ColorAdjustSheet: View {
    enum Mode { case hueSaturation, colorBalance }

    let model: EditorModel
    let mode: Mode
    @Environment(\.dismiss) private var dismiss
    @State private var values = [0.0, 0.0, 0.0]
    @State private var stroke = true
    @State private var fill = true
    @State private var shadow = true

    private var titles: [LocalizedStringKey] {
        mode == .hueSaturation ? ["Hue", "Saturation", "Brightness"] : ["Red", "Green", "Blue"]
    }

    private var scope: Element.ColorScope {
        var scope: Element.ColorScope = []
        if stroke { scope.insert(.stroke) }
        if fill { scope.insert(.fill) }
        if shadow { scope.insert(.shadow) }
        return scope
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(0..<3, id: \.self) { index in
                        ValueSlider(title: titles[index], value: values[index], range: -100...100,
                                    format: .number.precision(.fractionLength(0))) {
                            values[index] = $0
                            preview()
                        }
                    }
                }
                Section("Apply To") {
                    Toggle("Stroke", isOn: $stroke)
                    Toggle("Fill", isOn: $fill)
                    Toggle("Shadow", isOn: $shadow)
                }
            }
            .formStyle(.grouped)
            .onChange(of: [stroke, fill, shadow]) { preview() }
            .navigationTitle(mode == .hueSaturation ? "Hue and Saturation" : "Color Balance")
            .hidingDocumentBackButton()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        model.editor.cancelColorAdjustment()
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Apply") {
                        model.editor.commitColorAdjustment()
                        dismiss()
                    }
                }
            }
        }
        .frame(minWidth: 340, minHeight: 420)
        .presentationDetents([.medium])
        .interactiveDismissDisabled()
    }

    private func preview() {
        let v = values.map { $0 / 100 }
        let mode = mode
        model.editor.previewColorAdjustment(scope: scope) { color in
            mode == .hueSaturation
                ? color.adjusting(hue: v[0], saturation: v[1], brightness: v[2])
                : color.colorBalance(red: v[0], green: v[1], blue: v[2])
        }
    }
}

struct DocumentSettingsSheet: View {
    let model: EditorModel
    @Environment(\.dismiss) private var dismiss
    /// Whether what is on the page grows with it, which keeps the page in proportion.
    @AppStorage("scalesArtwork") private var scalesArtwork = false

    fileprivate static let presets: [(String, Size2)] = [
        ("Letter", Size2(612, 792)), ("Legal", Size2(612, 1008)), ("Tabloid", Size2(792, 1224)),
        ("A3", Size2(842, 1191)), ("A4", Size2(595, 842)), ("A5", Size2(420, 595)),
        ("Screen 1024 × 768", Size2(1024, 768)), ("HD 1920 × 1080", Size2(1920, 1080)), ("Square 1024", Size2(1024, 1024)),
    ]

    var body: some View {
        let drawing = model.observe { $0.drawing }
        let unit = drawing.settings.units
        NavigationStack {
            Form {
                Section("Size") {
                    dimension("Width", points: drawing.size.width, unit: unit) {
                        resize(Size2($0, scalesArtwork ? drawing.size.height * $0 / drawing.size.width : drawing.size.height))
                    }
                    dimension("Height", points: drawing.size.height, unit: unit) {
                        resize(Size2(scalesArtwork ? drawing.size.width * $0 / drawing.size.height : drawing.size.width, $0))
                    }
                    Toggle(isOn: $scalesArtwork) {
                        Text("Scale Artwork")
                        Text("Keeps the proportions and resizes everything with the page")
                    }
                    Menu("Presets") {
                        ForEach(Self.presets, id: \.0) { name, size in
                            Button(name) { resize(size) }
                        }
                    }
                    Button("Swap Width and Height") {
                        model.editor.setSize(Size2(drawing.size.height, drawing.size.width))
                    }
                    Picker("Units", selection: setting(\.units)) {
                        ForEach(DocumentUnit.allCases, id: \.self) { Text(LocalizedStringKey($0.rawValue)).tag($0) }
                    }
                }
                Section("Grid and Snapping") {
                    dimension("Grid Spacing", points: drawing.settings.gridSpacing, unit: unit) { value in
                        model.editor.updateSettings { $0.gridSpacing = value }
                    }
                    Toggle("Show Grid", isOn: setting(\.showGrid))
                    Toggle("Snap to Grid", isOn: setting(\.snapToGrid))
                    Toggle("Snap to Points", isOn: setting(\.snapToPoints))
                    Toggle("Snap to Edges", isOn: setting(\.snapToEdges))
                    Toggle("Dynamic Guides", isOn: setting(\.dynamicGuides))
                }
                Section("View") {
                    Toggle("Show Rulers", isOn: setting(\.rulersVisible))
                    Toggle("Show Guides", isOn: setting(\.showsGuides))
                    Toggle("Outline Mode", isOn: setting(\.outlineMode))
                    Toggle("Isolate Active Layer", isOn: setting(\.isolateActiveLayer))
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Document")
            .hidingDocumentBackButton()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .frame(minWidth: 360, minHeight: 480)
    }

    private func resize(_ size: Size2) {
        model.editor.setSize(size, scalingArtwork: scalesArtwork)
        if scalesArtwork { model.canvas.zoomToFit() }
    }

    private func setting<T>(_ path: WritableKeyPath<DrawingSettings, T> & Sendable) -> Binding<T> {
        Binding(get: { model.observe { $0.drawing.settings[keyPath: path] } },
                set: { value in model.editor.updateSettings { $0[keyPath: path] = value } })
    }

    private func dimension(_ title: LocalizedStringKey, points: Double, unit: DocumentUnit,
                           set: @escaping (Double) -> Void) -> some View {
        DimensionField(title: title, value: points / unit.pointsPerUnit, unit: unit) { set($0 * unit.pointsPerUnit) }
    }
}

/// A length that takes effect once it has been typed in full. A text field hands over every
/// digit on the way, and each would resize the page.
private struct DimensionField: View {
    let title: LocalizedStringKey
    let value: Double
    let unit: DocumentUnit
    let set: (Double) -> Void
    @State private var typed: Double?
    @FocusState private var isFocused: Bool

    private static let digits = 3

    var body: some View {
        LabeledContent(title) {
            HStack {
                TextField(title, value: Binding(get: { typed ?? value }, set: { take($0) }),
                          format: .number.precision(.fractionLength(0...Self.digits)))
                    .labelsHidden()
                    .multilineTextAlignment(.trailing)
                    .focused($isFocused)
                    .onSubmit { commit() }
                    #if os(iOS)
                    .keyboardType(.decimalPad)
                    #endif
                Text(verbatim: unit.abbreviation).foregroundStyle(.secondary)
            }
        }
        .onChange(of: isFocused) { if !isFocused { commit() } }
        // Done closes the sheet with the field still being typed in.
        .onDisappear { commit() }
    }

    private func take(_ next: Double) {
        typed = next
        if !isFocused { commit() }
    }

    private func commit() {
        guard let typed else { return }
        self.typed = nil
        // The field rounds what it shows, and handing that back is no change.
        if abs(typed - value) > 0.5 * pow(10, -Double(Self.digits)) { set(typed) }
    }
}

/// The basics of a new drawing: page size, orientation and units. The last
/// choice is offered again.
struct NewDrawingSheet: View {
    let model: EditorModel
    @Environment(\.dismiss) private var dismiss
    @AppStorage(Preferences.pageWidth) private var width = 1024.0
    @AppStorage(Preferences.pageHeight) private var height = 768.0
    @AppStorage(Preferences.pageUnits) private var units = DocumentUnit.points

    var body: some View {
        NavigationStack {
            Form {
                Section("Size") { PageFields() }
            }
            .formStyle(.grouped)
            .navigationTitle("New Drawing")
            .hidingDocumentBackButton()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        // Keeps the standard page, and does not ask again.
                        model.editor.setUpPage()
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create") {
                        model.setUpPage(size: Size2(width, height), units: units)
                        dismiss()
                    }
                }
            }
        }
        .frame(minWidth: 360, minHeight: 360)
        .interactiveDismissDisabled()
    }
}

/// The size and units new drawings start with, for a sheet or the settings.
struct PageFields: View {
    @AppStorage(Preferences.pageWidth) private var width = 1024.0
    @AppStorage(Preferences.pageHeight) private var height = 768.0
    @AppStorage(Preferences.pageUnits) private var units = DocumentUnit.points

    private var landscape: Binding<Bool> {
        Binding(get: { width > height },
                set: { wanted in
                    if wanted != (width > height) { (width, height) = (height, width) }
                })
    }

    var body: some View {
        Picker("Presets", selection: preset) {
            ForEach(DocumentSettingsSheet.presets, id: \.0) { name, _ in
                Text(verbatim: name).tag(String?.some(name))
            }
            Text("Custom").tag(String?.none)
        }
        Picker("Orientation", selection: landscape) {
            Text("Portrait").tag(false)
            Text("Landscape").tag(true)
        }
        .pickerStyle(.segmented)
        .disabled(width == height)
        field("Width", $width)
        field("Height", $height)
        Picker("Units", selection: $units) {
            ForEach(DocumentUnit.allCases, id: \.self) { Text(LocalizedStringKey($0.rawValue)).tag($0) }
        }
    }

    /// The preset matching the current size, either way up.
    private var preset: Binding<String?> {
        Binding(get: {
            DocumentSettingsSheet.presets.first {
                ($0.1.width == width && $0.1.height == height) || ($0.1.width == height && $0.1.height == width)
            }?.0
        }, set: { name in
            guard let size = DocumentSettingsSheet.presets.first(where: { $0.0 == name })?.1 else { return }
            let turned = width > height
            (width, height) = (size.width, size.height)
            if size.width != size.height, turned != (width > height) { (width, height) = (height, width) }
        })
    }

    private func field(_ title: LocalizedStringKey, _ points: Binding<Double>) -> some View {
        LabeledContent(title) {
            HStack {
                TextField(title, value: Binding(
                    get: { points.wrappedValue / units.pointsPerUnit },
                    set: { points.wrappedValue = max(Drawing.minimumDimension, $0 * units.pointsPerUnit) }),
                    format: .number.precision(.fractionLength(0...3)))
                    .labelsHidden()
                    .multilineTextAlignment(.trailing)
                    #if os(iOS)
                    .keyboardType(.decimalPad)
                    #endif
                Text(verbatim: units.abbreviation).foregroundStyle(.secondary)
            }
        }
    }
}

extension View {
    /// Sheets and popovers must not inherit the document's back button.
    func hidingDocumentBackButton() -> some View {
        #if os(iOS)
        navigationBarBackButtonHidden()
        #else
        self
        #endif
    }
}
