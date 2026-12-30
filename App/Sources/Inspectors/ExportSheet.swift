import InkCoreGraphics
import InkModel
import SwiftUI

struct ExportSheet: View {
    let model: EditorModel
    let name: String
    @Environment(\.dismiss) private var dismiss
    @State private var format = ExportFormat.png
    @State private var scale = 2.0
    @State private var file: DataFile?
    @State private var saving = false
    @State private var preview: CGImage?
    @State private var scope = Scope.artboard
    @State private var layer: LayerID?
    /// Off fits the page to what is exported instead.
    @State private var trimToArtboard = true

    private enum Scope: Hashable { case artboard, selection, layer }

    private var exportScope: ExportScope {
        switch scope {
        case .artboard: .artboard
        case .selection: .selection(model.editor.selection.elements)
        case .layer: .layer(layer ?? model.editor.drawing.finished.activeLayerID)
        }
    }

    /// The part of the drawing that will be written.
    private var drawing: Drawing {
        model.editor.drawing.scoped(to: exportScope, trim: !trimToArtboard, textEngine: model.editor.textEngine,
                                    areaEngine: model.editor.booleanEngine)
    }

    private var item: ExportedDrawing {
        ExportedDrawing(drawing: drawing, format: format, scale: scale, name: name)
    }

    var body: some View {
        page
            .task(id: [AnyHashable(exportScope), AnyHashable(trimToArtboard)]) {
                preview = try? DrawingExporter().thumbnail(drawing, maxDimension: 640)
            }
            .fileExporter(isPresented: $saving, document: file, contentType: format.type, defaultFilename: name) { result in
                switch result {
                case .success(let url):
                    #if os(macOS)
                    let folder = FileManager.default.displayName(atPath: url.deletingLastPathComponent().path)
                    model.confirm(String(localized: "Saved to \(folder)"))
                    #else
                    // Folders picked through Files often have internal names.
                    model.confirm(String(localized: "Saved to Files"))
                    #endif
                    dismiss()
                case .failure(let error):
                    model.errorMessage = error.localizedDescription
                }
            }
    }

    private func save() {
        do {
            file = DataFile(data: try format.data(for: drawing, scale: scale))
            saving = true
        } catch {
            model.errorMessage = error.localizedDescription
        }
    }

    #if os(macOS)
    /// What will be written on the left, how on the right.
    private var page: some View {
        let layers = model.editor.drawing.finished.layers
        return VStack(spacing: 20) {
            HStack(alignment: .top, spacing: 22) {
                picture
                VStack(alignment: .leading, spacing: 12) {
                    Text("Export").font(.title3.weight(.semibold)).padding(.bottom, 4)
                    PageRow(title: "Content", selection: scope, pages: scopes) { scope = $0 }
                        .tooltip(.exportContent)
                    if scope == .layer {
                        InspectorRow("Layer") {
                            menu(layers.first { $0.id == chosenLayer }?.name ?? "") {
                                Picker("Layer", selection: Binding(get: { chosenLayer }, set: { layer = $0 })) {
                                    ForEach(layers.reversed()) { Text(verbatim: $0.name).tag($0.id) }
                                }
                            }
                        }
                        .tooltip(.exportLayer)
                    }
                    InspectorRow("Format") {
                        menu(format.title) {
                            Picker("Format", selection: $format) {
                                ForEach(ExportFormat.allCases) { Text(verbatim: $0.title).tag($0) }
                            }
                        }
                    }
                    .tooltip(.exportFormat)
                    if format.isRaster {
                        InspectorRow("Scale") {
                            ChoiceRow(choices: [1.0, 2.0, 3.0, 4.0], selection: scale, name: { "\(Int($0))×" },
                                      onPick: { scale = $0 }) { Text(verbatim: "\(Int($0))×").font(Panel.label) }
                                .frame(width: Panel.choices)
                        }
                        .tooltip(.exportScale)
                    }
                    if scope != .selection {
                        Toggle("Trim to Artboard", isOn: $trimToArtboard)
                            .font(Panel.label)
                            .panelSwitch()
                            .frame(minHeight: Panel.row)
                            .tooltip(.exportTrim)
                    }
                }
                .frame(width: 250)
            }
            HStack(spacing: 8) {
                ShareLink(item: item, preview: SharePreview(name)) { Image(systemName: "square.and.arrow.up") }
                    .tooltip(.exportShare)
                    .accessibilityLabel("Share…")
                Button { model.printDrawing(drawing) } label: { Image(systemName: "printer") }
                    .tooltip(.exportPrint)
                    .accessibilityLabel("Print…")
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Export…") { save() }.keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
                    .tooltip(.exportSave)
            }
            .controlSize(.large)
        }
        .padding(22)
        .fixedSize()
    }

    /// Also the way to drag the drawing into another app.
    private var picture: some View {
        let size = drawing.size, factor = format.isRaster ? scale : 1
        return VStack(spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 12).fill(.fill.quaternary)
                if let preview {
                    Image(decorative: preview, scale: 1)
                        .resizable()
                        .scaledToFit()
                        .shadow(color: .black.opacity(0.25), radius: 8, y: 3)
                        .padding(18)
                        .draggable(item)
                        .accessibilityLabel(Text(verbatim: name))
                }
            }
            .frame(width: 340, height: 256)
            Text(verbatim: "\(Int((size.width * factor).rounded())) × \(Int((size.height * factor).rounded())) \(format.isRaster ? "px" : "pt")")
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.secondary)
        }
    }

    private var chosenLayer: LayerID { layer ?? model.editor.drawing.finished.activeLayerID }

    private var scopes: [(value: Scope, name: LocalizedStringKey)] {
        model.editor.selection.isEmpty ? [(.artboard, "Artboard"), (.layer, "Layer")]
            : [(.artboard, "Artboard"), (.selection, "Selection"), (.layer, "Layer")]
    }

    private func menu(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        Menu { content().pickerStyle(.inline).labelsHidden() } label: { MenuPill(text: Text(verbatim: title)) }
            .buttonStyle(.plain)
    }
    #else
    private var page: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Content", selection: $scope) {
                        Text("Artboard").tag(Scope.artboard)
                        if !model.editor.selection.isEmpty { Text("Selection").tag(Scope.selection) }
                        Text("Layer").tag(Scope.layer)
                    }
                    .pickerStyle(.segmented)
                    if scope == .layer {
                        Picker("Layer", selection: Binding(get: { layer ?? model.editor.drawing.finished.activeLayerID },
                                                           set: { layer = $0 })) {
                            ForEach(model.editor.drawing.finished.layers.reversed()) { Text(verbatim: $0.name).tag($0.id) }
                        }
                    }
                    if scope != .selection {
                        Toggle("Trim to Artboard", isOn: $trimToArtboard)
                    }
                }
                Picker("Format", selection: $format) {
                    ForEach(ExportFormat.allCases) { Text(verbatim: $0.title).tag($0) }
                }
                if format.isRaster {
                    Picker("Scale", selection: $scale) {
                        ForEach([1.0, 2.0, 3.0, 4.0], id: \.self) { Text(verbatim: "\(Int($0))×").tag($0) }
                    }
                    .pickerStyle(.segmented)
                }
                if let preview {
                    Section {
                        // Also the way to drag the drawing into another app.
                        Image(decorative: preview, scale: 1)
                            .resizable()
                            .scaledToFit()
                            .frame(maxWidth: .infinity, maxHeight: 160)
                            .draggable(item)
                            .accessibilityLabel(Text(verbatim: name))
                    }
                }
                Section {
                    ShareLink(item: item, preview: SharePreview(name)) {
                        Label("Share…", systemImage: "square.and.arrow.up")
                    }
                    Button("Save to Files…", systemImage: "folder") { save() }
                    Button("Save to Photos", systemImage: "photo") {
                        model.saveToPhotos(drawing)
                        dismiss()
                    }
                    Button("Print…", systemImage: "printer") { model.printDrawing(drawing) }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Export")
            .hidingDocumentBackButton()
            .toolbar {
                // Leaving exports nothing, so it says and looks like it.
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.tint(.red) }
            }
        }
        .frame(minWidth: 340, minHeight: 360)
    }
    #endif
}
