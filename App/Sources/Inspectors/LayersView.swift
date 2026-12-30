import InkCoreGraphics
import InkEditing
import InkModel
import SwiftUI

/// Layers, front first.
struct LayersView: View {
    let model: EditorModel

    #if os(iOS)
    private static let gap = 12.0, button = 32.0, margin = 8.0, inset = 16.0
    #else
    private static let gap = 8.0, button = 20.0, margin = 8.0, inset = 14.0
    #endif

    @State private var renaming: LayerID?
    @State private var name = ""

    private static var name: Font {
        #if os(iOS)
        .body
        #else
        Panel.label
        #endif
    }

    private static var title: Font {
        #if os(iOS)
        .headline
        #else
        Panel.title
        #endif
    }

    var body: some View {
        let drawing = model.observedDrawing
        VStack(spacing: 0) {
            // Also keeps the first row clear of the panel's rounded corners.
            header(activeID: drawing.activeLayerID)

            List {
                ForEach(drawing.workingLayers.reversed()) { layer in
                    row(layer, active: layer.id == drawing.activeLayerID)
                }
                .onMove { source, destination in
                    move(source, to: destination, count: drawing.layers.count)
                }
            }
            #if os(iOS)
            .listStyle(.plain)
            #else
            // The glass it lies on shows through.
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            #endif

            Divider()
            // Both belong to the selected layer.
            VStack(spacing: 8) {
                HStack {
                    Text("Blend Mode").font(Panel.label)
                    Spacer()
                    #if os(macOS)
                    BlendModeMenu(mode: drawing.activeLayer.blendMode, tip: .layerBlend) {
                        model.editor.setLayer(drawing.activeLayerID, blendMode: $0)
                    }
                    #else
                    Picker("Blend Mode", selection: Binding(
                        get: { drawing.activeLayer.blendMode },
                        set: { model.editor.setLayer(drawing.activeLayerID, blendMode: $0) })) {
                        ForEach(InkBlendMode.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .fixedSize()
                    #endif
                }
                ValueSlider(title: "Opacity", tip: .layerOpacity, value: drawing.activeLayer.opacity * 100, range: 0...100,
                            onEditing: { model.setInteracting($0, name: "Layer Opacity") }) {
                    model.editor.setLayer(drawing.activeLayerID, opacity: $0 / 100)
                }
            }
            .padding(.horizontal, Self.inset)
            .padding(.vertical, 12)
        }
        .alert("Rename Layer", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $name)
            Button("Rename") {
                if let renaming { model.editor.renameLayer(renaming, to: name) }
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    private func header(activeID: LayerID) -> some View {
        HStack(spacing: 4) {
            Text("Layers").font(Self.title)
            Spacer()
            if model.hasSelection {
                Button("Move Selection Here", systemImage: "arrow.down.to.line") {
                    model.editor.moveSelection(toLayer: activeID)
                }
                .tooltip(.moveToLayer)
            }
            Button("Add Layer", systemImage: "plus") { model.editor.addLayer() }
                .tooltip(.addLayer)
        }
        .labelStyle(BarIconLabel())
        .buttonStyle(.borderless)
        #if os(iOS)
        .padding(.leading, 20)
        .padding(.trailing, 8)
        .padding(.top, 8)
        .padding(.bottom, 4)
        #else
        .padding(.leading, 14)
        .padding(.trailing, 10)
        .padding(.top, 10)
        .padding(.bottom, 4)
        #endif
    }

    /// Visibility stays on the row; the rest is a swipe or a long press away.
    private func row(_ layer: InkLayer, active: Bool) -> some View {
        HStack(spacing: Self.gap) {
            LayerThumbnail(layer: layer, model: model)
                .tooltip(Tip("\(layer.name)", Tip.layerRow.use))
            Text(verbatim: layer.name)
                .font(Self.name)
                .lineLimit(1)
                .layoutPriority(1)
                .foregroundStyle(layer.visible ? .primary : .secondary)
            // The colour this layer's selections are outlined in.
            Circle().fill(layer.highlightColor.color).frame(width: 7, height: 7)
            Spacer(minLength: 0)
            if layer.locked {
                Button { toggleLock(layer) } label: {
                    Image(systemName: "lock.fill").frame(width: Self.button, height: Self.button)
                }
                .accessibilityLabel(Text("Unlock layer"))
                .tooltip(.unlockLayer)
            }
            Button {
                model.editor.setLayer(layer.id, visible: !layer.visible)
            } label: {
                Image(systemName: layer.visible ? "eye" : "eye.slash").frame(width: Self.button, height: Self.button)
            }
            .accessibilityLabel(layer.visible ? Text("Hide layer") : Text("Show layer"))
            .tooltip(.layerVisibility)
        }
        .buttonStyle(.borderless)
        .tint(.secondary)
        // The pill is part of the row itself, not of the cell behind it, so
        // that pressing and swiping pick up the pill and nothing around it.
        .padding(.vertical, Self.gap / 2)
        .padding(.leading, Self.gap + 2)
        .padding(.trailing, 8)
        .background {
            if active { AnyShape.control.fill(Color.accentColor.opacity(0.14)) }
        }
        .contentShape(.control)
        .pickedUpAsPill()
        #if os(macOS)
        .simultaneousGesture(TapGesture(count: 2).onEnded { rename(layer) })
        #endif
        .onTapGesture { model.editor.activateLayer(layer.id) }
        .listRowSeparator(.hidden)
        .listRowInsets(EdgeInsets(top: Self.margin / 4, leading: Self.margin, bottom: Self.margin / 4, trailing: Self.margin))
        .listRowBackground(Color.clear)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(active ? .isSelected : [])
        .swipeActions(edge: .trailing) {
            // Neutral but for the one that destroys.
            if model.editor.canDeleteLayer { deleteButton(layer).labelStyle(.titleOnly).tint(.red) }
            duplicateButton(layer).labelStyle(.titleOnly).tint(.gray)
        }
        .swipeActions(edge: .leading) {
            lockButton(layer).labelStyle(.titleOnly).tint(.gray)
            renameButton(layer).labelStyle(.titleOnly).tint(.gray)
        }
        .contextMenu {
            renameButton(layer)
            lockButton(layer)
            duplicateButton(layer)
            // The row's grey tint would otherwise reach into the menu.
            deleteButton(layer).tint(.red).disabled(!model.editor.canDeleteLayer)
        }
    }

    private func renameButton(_ layer: InkLayer) -> some View {
        Button("Rename", systemImage: "pencil") { rename(layer) }
    }

    private func rename(_ layer: InkLayer) {
        name = layer.name
        renaming = layer.id
    }

    private func lockButton(_ layer: InkLayer) -> some View {
        Button(layer.locked ? "Unlock" : "Lock",
               systemImage: layer.locked ? "lock.open" : "lock") { toggleLock(layer) }
    }

    private func duplicateButton(_ layer: InkLayer) -> some View {
        Button("Duplicate", systemImage: "plus.square.on.square") { model.editor.duplicateLayer(layer.id) }
    }

    private func deleteButton(_ layer: InkLayer) -> some View {
        Button("Delete", systemImage: "trash", role: .destructive) { model.editor.deleteLayer(layer.id) }
    }

    private func toggleLock(_ layer: InkLayer) {
        model.editor.setLayer(layer.id, locked: !layer.locked)
    }

    /// The list shows layers reversed, so translate its indices.
    private func move(_ source: IndexSet, to destination: Int, count: Int) {
        guard let from = source.first else { return }
        let target = destination > from ? destination - 1 : destination
        model.editor.moveLayer(from: count - 1 - from, to: count - 1 - target)
    }
}

/// An icon with room around it to be hit.
private struct BarIconLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.icon
            #if os(iOS)
            .font(.title3)
            .frame(width: 44, height: 40)
            #else
            .frame(width: 24, height: 22)
            #endif
            .contentShape(Rectangle())
    }
}

/// A small picture of one layer's contents on the page.
private extension View {
    /// The preview lifted by a long press is the same pill as the row.
    @ViewBuilder func pickedUpAsPill() -> some View {
        #if os(iOS)
        contentShape([.contextMenuPreview, .dragPreview], Capsule())
        #else
        self
        #endif
    }
}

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
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .overlay { RoundedRectangle(cornerRadius: 4).strokeBorder(.quaternary) }
        #if os(iOS)
        .frame(width: 40, height: 32)
        #else
        .frame(width: 30, height: 22)
        #endif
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
            only.blendMode = .normal
            drawing.layers = [only]
            let rendered = await Self.render(drawing)
            // A render cannot be stopped, and a late one must not replace a newer picture.
            if !Task.isCancelled { image = rendered }
        }
    }

    @concurrent private static func render(_ drawing: Drawing) async -> CGImage? {
        try? DrawingExporter().thumbnail(drawing, maxDimension: 96)
    }
}
