import InkCoreGraphics
import InkEditing
import InkModel
import SwiftUI

/// Layers, front first.
struct LayersView: View {
    let model: EditorModel
    @State private var renaming: LayerID?
    @State private var name = ""

    var body: some View {
        let drawing = model.observe { $0.drawing }
        VStack(spacing: 0) {
            List {
                ForEach(drawing.layers.reversed()) { layer in
                    row(layer, active: layer.id == drawing.activeLayerID)
                }
                .onMove { source, destination in
                    move(source, to: destination, count: drawing.layers.count)
                }
            }
            .listStyle(.plain)

            Divider()
            HStack {
                Button("Add Layer", systemImage: "plus") { model.editor.addLayer() }
                Button("Duplicate Layer", systemImage: "plus.square.on.square") {
                    model.editor.duplicateLayer(drawing.activeLayerID)
                }
                Button("Move Selection Here", systemImage: "arrow.down.to.line") {
                    model.editor.moveSelection(toLayer: drawing.activeLayerID)
                }
                .disabled(model.observe { $0.selection.isEmpty })
                Spacer()
                Button("Delete Layer", systemImage: "trash", role: .destructive) {
                    model.editor.deleteLayer(drawing.activeLayerID)
                }
                .disabled(drawing.layers.count < 2)
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .padding(10)

            ValueSlider(title: "Layer Opacity", value: drawing.activeLayer.opacity * 100, range: 0...100,
                        onEditing: { model.setInteracting($0, name: "Layer Opacity") }) {
                model.editor.setLayer(drawing.activeLayerID, opacity: $0 / 100)
            }
            .padding([.horizontal, .bottom], 10)
        }
        .alert("Rename Layer", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $name)
            Button("Rename") {
                if let renaming { model.editor.renameLayer(renaming, to: name) }
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    private func row(_ layer: InkLayer, active: Bool) -> some View {
        HStack(spacing: 10) {
            Button {
                model.editor.setLayer(layer.id, visible: !layer.visible)
            } label: {
                Image(systemName: layer.visible ? "eye" : "eye.slash").frame(width: 22)
            }
            .accessibilityLabel(layer.visible ? Text("Hide layer") : Text("Show layer"))
            Button {
                model.editor.setLayer(layer.id, locked: !layer.locked)
            } label: {
                Image(systemName: layer.locked ? "lock.fill" : "lock.open").frame(width: 22)
            }
            .accessibilityLabel(layer.locked ? Text("Unlock layer") : Text("Lock layer"))
            Circle().fill(layer.highlightColor.color).frame(width: 9, height: 9)
            LayerThumbnail(layer: layer, model: model)
            Text(verbatim: layer.name).lineLimit(1)
            Spacer()
            Text(verbatim: "\(layer.elements.count)").foregroundStyle(.secondary).monospacedDigit()
        }
        .buttonStyle(.borderless)
        .contentShape(Rectangle())
        .onTapGesture { model.editor.activateLayer(layer.id) }
        .listRowBackground(active ? Color.accentColor.opacity(0.18) : Color.clear)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(active ? .isSelected : [])
        .contextMenu {
            Button("Rename…") {
                name = layer.name
                renaming = layer.id
            }
            Button("Duplicate") { model.editor.duplicateLayer(layer.id) }
            Button("Delete", role: .destructive) { model.editor.deleteLayer(layer.id) }
                .disabled(!model.editor.canDeleteLayer)
        }
    }

    /// The list shows layers reversed, so translate its indices.
    private func move(_ source: IndexSet, to destination: Int, count: Int) {
        guard let from = source.first else { return }
        let target = destination > from ? destination - 1 : destination
        model.editor.moveLayer(from: count - 1 - from, to: count - 1 - target)
    }
}

/// A small picture of one layer's contents on the page.
private struct LayerThumbnail: View {
    let layer: InkLayer
    let model: EditorModel
    @State private var image: CGImage?

    var body: some View {
        let size = model.editor.drawing.size
        Group {
            if let image {
                Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: .fit)
            } else {
                Color.white.aspectRatio(size.width / max(1, size.height), contentMode: .fit)
            }
        }
        .frame(width: 40, height: 32)
        .accessibilityHidden(true)
        // Restarting cancels the sleep, so a drag renders once, at its end.
        .task(id: layer.elements) {
            if image != nil {
                guard (try? await Task.sleep(for: .milliseconds(250))) != nil else { return }
            }
            var drawing = model.editor.drawing
            var only = layer
            only.visible = true
            only.opacity = 1
            drawing.layers = [only]
            image = await Self.render(drawing)
        }
    }

    @concurrent private static func render(_ drawing: Drawing) async -> CGImage? {
        try? DrawingExporter().thumbnail(drawing, maxDimension: 96)
    }
}
