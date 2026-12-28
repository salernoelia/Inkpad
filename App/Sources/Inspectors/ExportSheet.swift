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
    @State private var trim = false

    private enum Scope: Hashable { case artboard, selection, layer }

    private var exportScope: ExportScope {
        switch scope {
        case .artboard: .artboard
        case .selection: .selection(model.editor.selection.elements)
        case .layer: .layer(layer ?? model.editor.drawing.activeLayerID)
        }
    }

    /// The part of the drawing that will be written.
    private var drawing: Drawing {
        model.editor.drawing.scoped(to: exportScope, trim: trim, textEngine: model.editor.textEngine)
    }

    private var item: ExportedDrawing {
        ExportedDrawing(drawing: drawing, format: format, scale: scale, name: name)
    }

    var body: some View {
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
                        Picker("Layer", selection: Binding(get: { layer ?? model.editor.drawing.activeLayerID },
                                                           set: { layer = $0 })) {
                            ForEach(model.editor.drawing.layers.reversed()) { Text(verbatim: $0.name).tag($0.id) }
                        }
                    }
                    if scope != .selection {
                        Toggle("Trim to Contents", isOn: $trim)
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
                    Button("Save to Files…", systemImage: "folder") {
                        do {
                            file = DataFile(data: try format.data(for: drawing, scale: scale))
                            saving = true
                        } catch {
                            model.errorMessage = error.localizedDescription
                        }
                    }
                    #if os(iOS)
                    Button("Save to Photos", systemImage: "photo") {
                        model.saveToPhotos(drawing)
                        dismiss()
                    }
                    #endif
                    Button("Print…", systemImage: "printer") { model.printDrawing(drawing) }
                }
            }
            .formStyle(.grouped)
            .task(id: [AnyHashable(exportScope), AnyHashable(trim)]) {
                preview = try? DrawingExporter().thumbnail(drawing, maxDimension: 640)
            }
            .navigationTitle("Export")
            .hidingDocumentBackButton()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .fileExporter(isPresented: $saving, document: file, contentType: format.type, defaultFilename: name) { result in
                if case .failure(let error) = result { model.errorMessage = error.localizedDescription }
            }
        }
        .frame(minWidth: 340, minHeight: 360)
    }
}
