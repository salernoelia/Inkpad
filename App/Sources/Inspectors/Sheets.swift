import InkEditing
import InkGeometry
import InkModel
import SwiftUI

/// A sheet of settings: a form under a bar to touch, and on the Mac a plain dialog with its
/// buttons along the bottom.
struct SheetPage<Content: View>: View {
    let title: LocalizedStringKey
    let confirm: LocalizedStringKey
    var minimum = CGSize(width: 360, height: 420)
    var confirmTip: Tip?
    let onConfirm: () -> Void
    var onCancel: (() -> Void)?
    @ViewBuilder let content: Content

    var body: some View {
        #if os(iOS)
        NavigationStack {
            Form { content }
                .formStyle(.grouped)
                .navigationTitle(title)
                .hidingDocumentBackButton()
                .toolbar {
                    if let onCancel {
                        ToolbarItem(placement: .cancellationAction) { Button("Cancel", action: onCancel) }
                    }
                    ToolbarItem(placement: .confirmationAction) { Button(confirm, action: onConfirm) }
                }
        }
        .frame(minWidth: minimum.width, minHeight: minimum.height)
        #else
        VStack(alignment: .leading, spacing: 18) {
            Text(title).font(.title3.weight(.semibold))
            Form { content }.formStyle(.columns)
            HStack {
                Spacer()
                if let onCancel { Button("Cancel", action: onCancel).keyboardShortcut(.cancelAction) }
                Button(confirm, action: onConfirm).keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
                    .tooltip(confirmTip)
            }
            .controlSize(.large)
        }
        .padding(22)
        .frame(width: 380)
        #endif
    }
}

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

    private var tips: [Tip] {
        mode == .hueSaturation ? [.hue, .saturation, .brightness] : [.red, .green, .blue]
    }

    private var scope: Element.ColorScope {
        var scope: Element.ColorScope = []
        if stroke { scope.insert(.stroke) }
        if fill { scope.insert(.fill) }
        if shadow { scope.insert(.shadow) }
        return scope
    }

    var body: some View {
        SheetPage(title: mode == .hueSaturation ? "Hue and Saturation" : "Color Balance", confirm: "Apply",
                  minimum: CGSize(width: 340, height: 420),
                  onConfirm: {
                      model.editor.commitColorAdjustment()
                      dismiss()
                  }, onCancel: {
                      model.editor.cancelColorAdjustment()
                      dismiss()
                  }) {
            Section {
                ForEach(0..<3, id: \.self) { index in
                    ValueSlider(title: titles[index], value: values[index], range: -100...100,
                                format: .number.precision(.fractionLength(0))) {
                        values[index] = $0
                        preview()
                    }
                    .tooltip(tips[index])
                }
            }
            #if os(iOS)
            Section("Apply To") { targets }
            #else
            LabeledContent("Apply To") { HStack(spacing: 14) { targets } }.padding(.top, 8)
            #endif
        }
        .onChange(of: [stroke, fill, shadow]) { preview() }
        .presentationDetents([.medium])
        .interactiveDismissDisabled()
    }

    @ViewBuilder private var targets: some View {
        Toggle("Stroke", isOn: $stroke).tooltip(.adjustStroke)
        Toggle("Fill", isOn: $fill).tooltip(.adjustFill)
        Toggle("Shadow", isOn: $shadow).tooltip(.adjustShadow)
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
        SheetPage(title: "Document", confirm: "Done", minimum: CGSize(width: 360, height: 480),
                  onConfirm: { dismiss() }) {
            #if os(iOS)
            Section("Size") {
                sizeFields(drawing, unit: unit)
                Toggle(isOn: $scalesArtwork) {
                    Text("Scale Artwork")
                    Text("Keeps the proportions and resizes everything with the page")
                }
                Menu("Presets") { presetButtons }
                swapButton(drawing.size).labelStyle(.titleOnly)
                unitPicker
            }
            Section("Grid and Snapping") {
                gridField(drawing, unit: unit)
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
            #else
            sizeFields(drawing, unit: unit)
            Toggle("Scale Artwork", isOn: $scalesArtwork)
                .tooltip(.scaleArtwork)
            LabeledContent("Presets") {
                HStack {
                    Menu("Choose…") { presetButtons }.fixedSize().tooltip(.pagePreset)
                    swapButton(drawing.size).labelStyle(.iconOnly).tooltip(.swapSize)
                }
            }
            unitPicker.tooltip(.units)
            gridField(drawing, unit: unit).tooltip(.gridSpacing).padding(.top, 14)
            Group {
                Toggle("Snap to Grid", isOn: setting(\.snapToGrid)).tooltip(.snapGrid)
                Toggle("Snap to Points", isOn: setting(\.snapToPoints)).tooltip(.snapPoints)
                Toggle("Snap to Edges", isOn: setting(\.snapToEdges)).tooltip(.snapEdges)
                Toggle("Dynamic Guides", isOn: setting(\.dynamicGuides)).tooltip(.dynamicGuides)
            }
            Toggle("Show Grid", isOn: setting(\.showGrid)).tooltip(.grid).padding(.top, 14)
            Toggle("Show Rulers", isOn: setting(\.rulersVisible)).tooltip(.rulers)
            Toggle("Show Guides", isOn: setting(\.showsGuides)).tooltip(.showGuides)
            Toggle("Outline Mode", isOn: setting(\.outlineMode)).tooltip(.outlineMode)
            Toggle("Isolate Active Layer", isOn: setting(\.isolateActiveLayer)).tooltip(.isolateLayer)
            #endif
        }
    }

    @ViewBuilder private func sizeFields(_ drawing: Drawing, unit: DocumentUnit) -> some View {
        dimension("Width", points: drawing.size.width, unit: unit) {
            resize(Size2($0, scalesArtwork ? drawing.size.height * $0 / drawing.size.width : drawing.size.height))
        }
        .tooltip(.pageWidth)
        dimension("Height", points: drawing.size.height, unit: unit) {
            resize(Size2(scalesArtwork ? drawing.size.width * $0 / drawing.size.height : drawing.size.width, $0))
        }
        .tooltip(.pageHeight)
    }

    private var presetButtons: some View {
        ForEach(Self.presets, id: \.0) { name, size in
            Button(name) { resize(size) }
        }
    }

    private func swapButton(_ size: Size2) -> some View {
        Button("Swap Width and Height", systemImage: "arrow.left.arrow.right") {
            model.editor.setSize(Size2(size.height, size.width))
        }
    }

    private var unitPicker: some View {
        Picker("Units", selection: setting(\.units)) {
            ForEach(DocumentUnit.allCases, id: \.self) { Text(LocalizedStringKey($0.rawValue)).tag($0) }
        }
    }

    private func gridField(_ drawing: Drawing, unit: DocumentUnit) -> some View {
        dimension("Grid Spacing", points: drawing.settings.gridSpacing, unit: unit) { value in
            model.editor.updateSettings { $0.gridSpacing = value }
        }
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
        SheetPage(title: "New Drawing", confirm: "Create", minimum: CGSize(width: 360, height: 360),
                  confirmTip: .createDrawing,
                  onConfirm: {
                      model.setUpPage(size: Size2(width, height), units: units)
                      dismiss()
                  }, onCancel: {
                      // Keeps the standard page, and does not ask again.
                      model.editor.setUpPage()
                      dismiss()
                  }) {
            #if os(iOS)
            Section("Size") { PageFields() }
            #else
            PageFields()
            #endif
        }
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
        .tooltip(.pagePreset)
        Picker("Orientation", selection: landscape) {
            Text("Portrait").tag(false)
            Text("Landscape").tag(true)
        }
        .pickerStyle(.segmented)
        .disabled(width == height)
        .tooltip(.orientation)
        field("Width", $width).tooltip(.pageWidth)
        field("Height", $height).tooltip(.pageHeight)
        Picker("Units", selection: $units) {
            ForEach(DocumentUnit.allCases, id: \.self) { Text(LocalizedStringKey($0.rawValue)).tag($0) }
        }
        .tooltip(.units)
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
