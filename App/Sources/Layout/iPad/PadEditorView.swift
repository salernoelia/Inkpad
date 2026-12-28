#if os(iOS)
import InkEditing
import InkModel
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// Touch first: the canvas fills the screen and controls float over it.
struct PadEditorView: View {
    @Bindable var model: EditorModel
    let name: String

    @AppStorage("toolRailTrailing") private var railTrailing = false
    @State private var showLayers = false
    @State private var importing = false
    @State private var photo: PhotosPickerItem?
    @State private var pickingPhoto = false

    var body: some View {
        CanvasArea(model: model)
            .ignoresSafeArea()
            .overlay(alignment: railTrailing ? .trailing : .leading) {
                ToolRail(model: model, trailing: $railTrailing)
                    .padding(12)
            }
            .overlay(alignment: .bottom) {
                VStack(spacing: 8) {
                    if model.observe({ $0.isDrawingWithPen }) {
                        Button("Finish Path", systemImage: "checkmark") { model.editor.finishPenPath() }
                            .buttonStyle(.glassProminent)
                    }
                    if model.tool.hasOptions {
                        ToolOptionsBar(model: model)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                            .glassEffect()
                    }
                }
                .padding(.bottom, 12)
            }
            // A sidebar where there is room, a sheet where there is not.
            .inspector(isPresented: $showLayers) {
                LayersView(model: model)
                    .inspectorColumnWidth(min: 260, ideal: 300, max: 360)
                    .presentationDetents([.medium, .large])
            }
            .toolbar { toolbar }
            .toolbarRole(.editor)
            .photosPicker(isPresented: $pickingPhoto, selection: $photo, matching: .images)
            .onChange(of: photo) { _, item in
                guard let item else { return }
                photo = nil
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self) { model.place(data) }
                }
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.image, .svg, .compressedSVG, .plainText]) { result in
                if case .success(let url) = result { model.place(contentsOf: url) }
            }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarLeading) {
            CommandButtons(commands: CommandRegistry.history, model: model)
        }
        // Few enough buttons to stay visible on an 11-inch iPad in portrait.
        ToolbarItemGroup(placement: .topBarTrailing) {
            Menu("Commands", systemImage: "square.on.square") {
                objectMenu
                Divider()
                Menu("Arrange") { CommandMenuContent(groups: CommandGroups.arrange, model: model) }
                Menu("Path") { CommandMenuContent(groups: CommandGroups.path, model: model) }
                Menu("Color") { CommandMenuContent(groups: CommandGroups.color, model: model) }
            }
            Menu("View", systemImage: "eye") { viewMenu }
        }
        ToolbarSpacer(.fixed, placement: .topBarTrailing)
        ToolbarItemGroup(placement: .topBarTrailing) {
            InspectorButton(title: "Fill", model: model) {
                SwatchChip(fill: model.style.fill).frame(width: 24, height: 24)
            } content: {
                FillInspector(model: model)
            }
            InspectorButton(title: "Stroke", model: model) {
                SwatchChip(fill: model.style.strokeVisible ? .color(model.style.stroke.color) : nil)
                    .frame(width: 24, height: 24)
                    .overlay { RoundedRectangle(cornerRadius: 2).fill(.background).frame(width: 10, height: 10) }
            } content: {
                StrokeInspector(model: model)
            }
            InspectorButton(title: "Appearance", model: model) {
                Image(systemName: "circle.lefthalf.filled.inverse")
            } content: {
                AppearanceInspector(model: model)
                Divider()
                ShadowInspector(model: model)
            }
            InspectorButton(title: "Text", model: model) {
                Image(systemName: "textformat.size")
            } content: {
                TextInspector(model: model)
            }
        }
        ToolbarSpacer(.fixed, placement: .topBarTrailing)
        ToolbarItemGroup(placement: .topBarTrailing) {
            Button("Layers", systemImage: "square.3.layers.3d.down.right") { showLayers.toggle() }
            Menu("Add", systemImage: "plus") {
                Button("Photo…", systemImage: "photo") { pickingPhoto = true }
                Button("Import File…", systemImage: "folder") { importing = true }
                CommandButtons(commands: [CommandRegistry.pasteboard[2]], model: model)
            }
            Button("Export", systemImage: "square.and.arrow.up") { model.sheet = .export }
        }
    }

    @ViewBuilder private var objectMenu: some View {
        CommandMenuContent(groups: [CommandRegistry.pasteboard, CommandRegistry.selection] + CommandGroups.object, model: model)
    }

    @ViewBuilder private var viewMenu: some View {
        CommandMenuContent(groups: [CommandRegistry.view, CommandRegistry.viewOptions], model: model)
        Divider()
        Button("Document Settings…", systemImage: "gearshape") { model.sheet = .documentSettings }
    }
}

/// A toolbar button that opens an inspector in a popover (a sheet when narrow).
private struct InspectorButton<Icon: View, Content: View>: View {
    let title: LocalizedStringKey
    let model: EditorModel
    @ViewBuilder let icon: Icon
    @ViewBuilder let content: Content
    @State private var shown = false

    var body: some View {
        Button {
            shown.toggle()
        } label: {
            icon
        }
        .accessibilityLabel(Text(title))
        .popover(isPresented: $shown) {
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) { content }
                        .padding()
                }
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .hidingDocumentBackButton()
            }
            .frame(minWidth: 320, idealWidth: 340, minHeight: 420, idealHeight: 520)
            .presentationDetents([.medium, .large])
        }
    }
}

/// The tools, one button per group. Holding a button shows its variants.
private struct ToolRail: View {
    let model: EditorModel
    @Binding var trailing: Bool
    /// The variant last used in each group.
    @State private var chosen: [Int: ToolKind] = [:]
    @GestureState private var offset = CGSize.zero

    var body: some View {
        VStack(spacing: 4) {
            Image(systemName: "line.3.horizontal")
                .foregroundStyle(.secondary)
                .frame(width: 44, height: 20)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 8, coordinateSpace: .global)
                    .updating($offset) { value, state, _ in state = value.translation }
                    .onEnded { value in
                        if abs(value.translation.width) > 150 { trailing = value.translation.width > 0 }
                    })
                .accessibilityLabel("Move tool bar to the other side")
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { trailing.toggle() }

            ForEach(Array(ToolKind.groups.enumerated()), id: \.offset) { index, group in
                button(for: group, index: index)
            }
            Divider().frame(width: 28).padding(.vertical, 2)
            outlineButton
        }
        .padding(6)
        .glassEffect(in: .rect(cornerRadius: 24))
        .offset(offset)
        .onChange(of: model.tool) { _, tool in
            if let index = ToolKind.groups.firstIndex(where: { $0.contains(tool) }) { chosen[index] = tool }
        }
    }

    /// Switches between the finished drawing and its bare outlines.
    private var outlineButton: some View {
        let outline = model.observe { $0.drawing.settings.outlineMode }
        return Button {
            model.editor.updateSettings { $0.outlineMode.toggle() }
        } label: {
            Image(systemName: "square.dashed")
                .font(.title3)
                .frame(width: 44, height: 44)
                .foregroundStyle(outline ? Color.accentColor : Color.primary)
                .background(outline ? Color.accentColor.opacity(0.18) : .clear, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Outline View")
        .accessibilityAddTraits(outline ? .isSelected : [])
    }

    @ViewBuilder private func button(for group: [ToolKind], index: Int) -> some View {
        let shown = group.contains(model.tool) ? model.tool : chosen[index] ?? group[0]
        let selected = group.contains(model.tool)
        let label = Image(systemName: shown.symbol)
            .font(.title3)
            .frame(width: 44, height: 44)
            .foregroundStyle(selected ? Color(uiColor: .systemBackground) : Color.primary)
            .background(selected ? Color.accentColor : .clear, in: Circle())
            .contentShape(Circle())
            .overlay(alignment: .bottomTrailing) {
                if group.count > 1 {
                    Image(systemName: "arrowtriangle.down.fill")
                        .font(.system(size: 6))
                        .foregroundStyle(.secondary)
                        .padding(5)
                }
            }

        if group.count == 1 {
            Button { model.tool = shown } label: { label }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(shown.title))
                .accessibilityAddTraits(selected ? .isSelected : [])
        } else {
            Menu {
                ForEach(group, id: \.self) { tool in
                    Button { model.tool = tool } label: {
                        Label { Text(tool.title) } icon: { Image(systemName: tool.symbol) }
                    }
                }
            } label: {
                label
            } primaryAction: {
                model.tool = shown
            }
            .menuOrder(.fixed)
            .accessibilityLabel(Text(shown.title))
            .accessibilityAddTraits(selected ? .isSelected : [])
        }
    }
}
#endif
