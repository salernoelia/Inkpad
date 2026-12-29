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
    @State private var railWidth: CGFloat = 56
    /// Whether the tools reach down to the bar along the bottom, as on a low screen.
    @State private var railIsLow = false
    @State private var bottomHeight: CGFloat = 0
    /// How far down the layers reach.
    @State private var layersBottom: CGFloat = 0
    @Environment(\.horizontalSizeClass) private var widthClass
    @Environment(\.verticalSizeClass) private var heightClass
    @Environment(\.dismiss) private var dismiss
    @State private var importing = false
    @State private var photo: PhotosPickerItem?
    @State private var pickingPhoto = false

    /// On a phone, and in a window as small as one, the tools run along the
    /// bottom: a rail would cover the page, or not fit at all.
    private var compact: Bool { widthClass == .compact || heightClass == .compact }

    var body: some View {
        // Controls keep clear of the rulers too.
        let ruler = model.showsRulers ? Rulers.thickness : 0
        let hasPill = model.isFocused || model.observe { $0.tileEdit != nil }
        CanvasArea(model: model)
            .overlay {
                if !compact {
                    GeometryReader { space in
                        ToolRail(model: model, trailing: $railTrailing, room: space.size.height)
                            .onGeometryChange(for: CGFloat.self, of: \.size.width) { railWidth = $0 }
                            .onGeometryChange(for: Bool.self) { rail in
                                (space.size.height - rail.size.height) / 2 < 72
                            } action: { railIsLow = $0 }
                            .frame(maxWidth: .infinity, maxHeight: .infinity,
                                   alignment: railTrailing ? .trailing : .leading)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .padding(railTrailing ? .top : [.top, .leading], ruler)
                    // The keyboard goes over it, as squeezing it is no use.
                    .ignoresSafeArea(.keyboard)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if !compact { StraightenButton(canvas: model.canvas).padding(20) }
            }
            .overlay(alignment: .bottom) {
                // Everything at the bottom is in one stack, so that nothing
                // covers anything else.
                VStack(spacing: 8) {
                    if compact { StraightenButton(canvas: model.canvas) }
                    GuidePill(model: model)
                    PathPickPill(model: model)
                    if model.showsToolOptions {
                        ToolOptionsBar(model: model)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                            .themedGlass()
                    }
                    if compact { ToolStrip(model: model) }
                }
                .padding(.horizontal, 12)
                .padding(.leading, ruler)
                .padding(railTrailing ? .trailing : .leading, railIsLow && !compact ? railWidth + 12 : 0)
                .padding(.bottom, compact ? 4 : 12)
                .onGeometryChange(for: CGFloat.self, of: \.size.height) { bottomHeight = $0 }
            }
            .overlay {
                // Clear of everything else that floats over the canvas.
                let rail = compact ? 12 : railWidth + 24
                ActionBar(model: model, margins: EdgeInsets(
                    top: 8 + ruler + (hasPill ? 52 : 0),
                    leading: ruler + (railTrailing ? 12 : rail),
                    bottom: bottomHeight + 8,
                    trailing: railTrailing ? rail : 12),
                    panel: showLayers && !compact ? CGSize(width: 372, height: layersBottom) : .zero)
            }
            // A floating panel where there is room, a sheet where there is not.
            .overlay { if !compact { layersPanel } }
            .sheet(isPresented: Binding(get: { showLayers && compact },
                                        set: { showLayers = $0 })) {
                LayersView(model: model)
                    .presentationDetents([.medium, .large])
            }
            .safeAreaInset(edge: .top, spacing: 0) { topBar }
            // The system's bar has glass that turns light or dark by what is under it.
            .toolbarVisibility(.hidden, for: .navigationBar)
            .background { SystemBarHider() }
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

    /// Slides in from the right, below the toolbar, leaving the canvas its size.
    private var layersPanel: some View {
        GeometryReader { space in
            ZStack(alignment: .topTrailing) {
                if showLayers {
                    let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
                    // Clear of the tool bar when that is on the same side.
                    let margin: CGFloat = railTrailing ? railWidth + 24 : 12
                    // As tall as its layers need, within reason.
                    let layers = CGFloat(model.observe { $0.drawing.workingLayers.count })
                    let height = min(max(layers * 56 + 200, 340), space.size.height * 0.7)
                    LayersView(model: model)
                        .scrollContentBackground(.hidden)
                        .frame(width: min(360, space.size.width - margin - 12),
                               height: min(height, space.size.height - 24))
                        .background(.regularMaterial, in: shape)
                        .clipShape(shape)
                        .shadow(color: .black.opacity(0.18), radius: 16, y: 6)
                        .padding(.trailing, margin)
                        .padding(.top, 12 + (model.showsRulers ? Rulers.thickness : 0)
                            + (model.isFocused || model.observe { $0.tileEdit != nil } ? 48 : 0))
                        .onGeometryChange(for: CGFloat.self, of: \.size.height) { layersBottom = $0 }
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            .animation(.snappy, value: showLayers)
        }
    }

    /// Rulers hang from a solid bar. Otherwise only the buttons are there, each group on its glass.
    private var topBar: some View {
        HStack(spacing: 10) {
            BarGroup { Button("Back", systemImage: "chevron.backward") { dismiss() } }
            if compact { compactButtons } else { buttons }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 4)
        // Clear of the window's own buttons.
        .containerCornerOffset(.leading, sizeToFit: true)
        .background {
            if model.showsRulers { Color(uiColor: .systemBackground).ignoresSafeArea(edges: [.top, .horizontal]) }
        }
    }

    /// The rest is on the tool strip.
    @ViewBuilder private var compactButtons: some View {
        TitleMenu(model: model, name: name)
        Spacer(minLength: 0)
        BarGroup {
            CommandButtons(commands: CommandRegistry.history, model: model)
            Menu("Document", systemImage: "ellipsis") {
                Button("Layers", systemImage: "square.3.layers.3d.down.right") { showLayers.toggle() }
                Button("Export", systemImage: "square.and.arrow.up") { model.sheet = .export }
                Menu("Add", systemImage: "plus") { addMenu }
                Divider()
                documentMenu
            }
            .menuOrder(.fixed)
        }
    }

    @ViewBuilder private var buttons: some View {
        BarGroup { CommandButtons(commands: CommandRegistry.history, model: model) }
        // Gives way to the buttons where there is little room.
        TitleMenu(model: model, name: name).frame(maxWidth: 260, alignment: .leading)
        Spacer(minLength: 0)
        BarGroup {
            // What acts on a selection is in the bar that appears with one.
            Menu("Document", systemImage: "ellipsis") { documentMenu }
                .menuOrder(.fixed)
        }
        BarGroup {
            InspectorButton(title: "Fill", model: model) {
                SwatchChip(fill: model.style.fill,
                           tile: model.style.fill?.pattern.flatMap { model.editor.drawing.patterns[$0.pattern] })
                    .frame(width: 24, height: 24)
            } content: {
                FillInspector(model: model)
            }
            InspectorButton(title: "Stroke", model: model) {
                SwatchChip(fill: model.style.strokeVisible ? .color(model.style.stroke.color) : nil)
                    .frame(width: 24, height: 24)
                    .overlay { Circle().fill(.background).frame(width: 10, height: 10) }
            } content: {
                StrokeInspector(model: model)
            }
            InspectorButton(title: "Appearance", model: model) {
                Image(systemName: "circle.lefthalf.filled.inverse")
            } content: {
                AppearanceInspector(model: model)
                Divider()
                EffectsInspector(model: model)
                Divider()
                ShadowInspector(model: model)
            }
            InspectorButton(title: "Text", model: model) {
                Image(systemName: "textformat.size")
            } content: {
                TextInspector(model: model)
            }
        }
        BarGroup {
            Button("Layers", systemImage: "square.3.layers.3d.down.right") { showLayers.toggle() }
            Menu("Add", systemImage: "plus") { addMenu }
            Button("Export", systemImage: "square.and.arrow.up") { model.sheet = .export }
        }
    }

    @ViewBuilder private var addMenu: some View {
        Button("Photo…", systemImage: "photo") { pickingPhoto = true }
        Button("Import File…", systemImage: "folder") { importing = true }
        ActionMenuContent(menu: .add, model: model)
    }

    /// What concerns the drawing as a whole. Zooming is a pinch away.
    @ViewBuilder private var documentMenu: some View {
        ActionMenuContent(menu: .overflow, model: model)
        Divider()
        CommandButtons(commands: CommandRegistry.view.filter { ["zoomFit", "zoomActual"].contains($0.id) },
                       model: model)
        Divider()
        options(["outline"])
        submenu("Show", "eye", ["grid", "rulers", "showGuides", "isolate"])
        submenu("Snap", "dot.squareshape.split.2x2", ["snapGrid", "snapPoints", "snapEdges", "guides"])
        CommandButtons(commands: CommandRegistry.guides.filter { $0.isEnabled(model) }, model: model)
        Divider()
        Button("Document Settings…", systemImage: "gearshape") { model.sheet = .documentSettings }
    }

    /// View settings, ticked while they are on.
    private func submenu(_ title: LocalizedStringKey, _ symbol: String, _ ids: [String]) -> some View {
        Menu(title, systemImage: symbol) { options(ids) }
    }

    private func options(_ ids: [String]) -> some View {
        ForEach(CommandRegistry.viewOptions.filter { ids.contains($0.id) }) { command in
            Toggle(isOn: Binding(get: { command.isOn?(model) ?? false },
                                 set: { _ in command.perform(model) })) {
                // Icons are for the entries beside submenus, which have one too.
                if ids.count == 1 {
                    Label(String(localized: command.title), systemImage: command.symbol)
                } else {
                    Text(command.title)
                }
            }
        }
    }
}

/// Buttons at the top that share a piece of glass.
private struct BarGroup<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        HStack(spacing: 0) { content }
            // Menus made here bring back the usual labels for what is in them.
            .labelStyle(BarIconStyle())
            .buttonStyle(.plain)
            .padding(.horizontal, 2)
            .frame(height: 44)
            .themedGlass()
            .fixedSize()
    }
}

private struct BarIconStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        // Keeps the title for VoiceOver.
        Label(configuration)
            .labelStyle(.iconOnly)
            .font(.system(size: 18, weight: .medium))
            .frame(width: 40, height: 44)
            .contentShape(Rectangle())
    }
}

/// A toolbar button that opens an inspector in a popover (a sheet when narrow).
private struct InspectorButton<Icon: View, Content: View>: View {
    let title: LocalizedStringKey
    let model: EditorModel
    @ViewBuilder let icon: Icon
    @ViewBuilder let content: Content
    @State private var shown = false
    /// What the content needs, so the popover is no taller than it.
    @State private var height = 420.0

    var body: some View {
        Button {
            shown.toggle()
        } label: {
            Label { Text(title) } icon: { icon }
        }
        .popover(isPresented: $shown) {
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) { content }
                        .padding([.horizontal, .bottom])
                        .padding(.top, 8)
                }
                .scrollBounceBehavior(.basedOnSize)
                .onScrollGeometryChange(for: Double.self) {
                    $0.contentSize.height + $0.contentInsets.top + $0.contentInsets.bottom
                } action: {
                    height = $1
                }
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .hidingDocumentBackButton()
            }
            .frame(width: 340, height: height)
            .presentationDetents([.medium, .large])
        }
    }
}

/// The tools, one button per group. Holding a button shows its variants.
private struct ToolRail: View {
    let model: EditorModel
    @Binding var trailing: Bool
    /// How tall it can be.
    let room: CGFloat
    @GestureState private var offset = CGSize.zero

    private static let padding = 6.0
    private static let grip = 20.0
    private static let spacing = 4.0

    var body: some View {
        // On a low screen the tools first move closer together, then shrink, and only then scroll.
        let count = Double(ToolKind.groups.count)
        let height = room - Self.padding * 2 - Self.grip
        let side = min(40, max(34, (height / count).rounded(.down)))
        let gap = min(Self.spacing, max(0, (height - side * count) / count))
        let needed = (side + gap) * count
        VStack(spacing: 0) {
            Capsule()
                .fill(.tertiary)
                .frame(width: 24, height: 5)
                .frame(width: side, height: Self.grip)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 8, coordinateSpace: .global)
                    .updating($offset) { value, state, _ in state = value.translation }
                    .onEnded { value in
                        if abs(value.translation.width) > 150 { trailing = value.translation.width > 0 }
                    })
                .accessibilityLabel("Move tool bar to the other side")
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { trailing.toggle() }

            ScrollView {
                VStack(spacing: gap) { ToolButtons(model: model, side: side) }.padding(.top, gap)
            }
            .scrollIndicators(.hidden)
            .scrollDisabled(needed <= height)
            .frame(width: side, height: max(0, min(needed, height)))
        }
        .padding(Self.padding)
        .themedGlass(cornerRadius: 24)
        .offset(offset)
    }
}

/// The tools in a row along the bottom of a small screen, next to the button
/// for how things look.
private struct ToolStrip: View {
    let model: EditorModel

    var body: some View {
        HStack(spacing: 0) {
            ScrollViewReader { scroller in
                ScrollView(.horizontal) {
                    // Spaced so that a phone shows half a tool at the end,
                    // which says that there are more.
                    HStack(spacing: 6) {
                        ToolButtons(model: model)
                    }
                    .padding(4)
                }
                .scrollIndicators(.hidden)
                .onChange(of: model.tool, initial: true) { _, tool in
                    guard let index = ToolKind.groups.firstIndex(where: { $0.contains(tool) }) else { return }
                    withAnimation(.snappy) { scroller.scrollTo(index) }
                }
            }
            Divider().frame(height: 28)
            StyleButton(model: model).padding(4)
        }
        .frame(height: 52)
        .frame(maxWidth: 720)
        .clipShape(Capsule())
        .themedGlass()
    }
}

/// Fill, stroke and the rest of an object's look behind one button, for
/// screens without room for one each.
private struct StyleButton: View {
    private enum Page: CaseIterable {
        case fill, stroke, appearance, text

        var title: LocalizedStringKey {
            switch self {
            case .fill: "Fill"
            case .stroke: "Stroke"
            case .appearance: "Appearance"
            case .text: "Text"
            }
        }
    }

    let model: EditorModel
    @State private var shown = false
    @State private var page = Page.fill

    var body: some View {
        Button { shown.toggle() } label: {
            SwatchChip(fill: model.style.strokeVisible ? .color(model.style.stroke.color) : nil)
                .frame(width: 30, height: 30)
                .overlay {
                    SwatchChip(fill: model.style.fill,
                               tile: model.style.fill?.pattern.flatMap { model.editor.drawing.patterns[$0.pattern] })
                        .frame(width: 18, height: 18)
                        .padding(2)
                        .background(.background, in: Circle())
                }
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Style")
        .sheet(isPresented: $shown) {
            VStack(spacing: 0) {
                Picker("Style", selection: $page) {
                    ForEach(Page.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .padding(.horizontal)
                .padding(.top, 24)
                .padding(.bottom, 12)
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) { inspector }
                        .padding([.horizontal, .bottom])
                        .padding(.top, 4)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
            .presentationDetents([.medium, .large])
            // The drawing stays in view, and in reach, while its look changes.
            .presentationBackgroundInteraction(.enabled(upThrough: .medium))
            .presentationDragIndicator(.visible)
        }
    }

    @ViewBuilder private var inspector: some View {
        switch page {
        case .fill: FillInspector(model: model)
        case .stroke: StrokeInspector(model: model)
        case .appearance:
            AppearanceInspector(model: model)
            Divider()
            EffectsInspector(model: model)
            Divider()
            ShadowInspector(model: model)
        case .text: TextInspector(model: model)
        }
    }
}

/// One button per group of tools, for its container to lay out.
private struct ToolButtons: View {
    let model: EditorModel
    var side: CGFloat = 44
    /// The variant last used in each group.
    @State private var chosen: [Int: ToolKind] = [:]

    var body: some View {
        ForEach(Array(ToolKind.groups.enumerated()), id: \.offset) { index, group in
            button(for: group, index: index).id(index)
        }
        .onChange(of: model.tool) { _, tool in
            if let index = ToolKind.groups.firstIndex(where: { $0.contains(tool) }) { chosen[index] = tool }
        }
    }

    @ViewBuilder private func button(for group: [ToolKind], index: Int) -> some View {
        let shown = group.contains(model.tool) ? model.tool : chosen[index] ?? group[0]
        let selected = group.contains(model.tool)
        let label = shown.icon
            .font(.system(size: (side * 0.45).rounded()))
            .frame(width: side, height: side)
            .foregroundStyle(selected ? Color(uiColor: .systemBackground) : Color.primary)
            .background(selected ? Color.accentColor : .clear, in: Circle())
            .contentShape(Circle())

        if group.count == 1 {
            Button { model.tool = shown } label: { label }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(shown.title))
                .accessibilityAddTraits(selected ? .isSelected : [])
        } else {
            Menu {
                ForEach(group, id: \.self) { tool in
                    Button { model.tool = tool } label: {
                        Label { Text(tool.title) } icon: { tool.icon }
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
