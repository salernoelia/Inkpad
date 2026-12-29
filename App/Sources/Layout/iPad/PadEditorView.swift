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
    @Environment(\.horizontalSizeClass) private var widthClass
    @Environment(\.verticalSizeClass) private var heightClass
    @State private var importing = false
    @State private var photo: PhotosPickerItem?
    @State private var pickingPhoto = false

    /// On a phone, and in a window as small as one, the tools run along the
    /// bottom: a rail would cover the page, or not fit at all.
    private var compact: Bool { widthClass == .compact || heightClass == .compact }

    var body: some View {
        // Controls keep clear of the rulers too.
        let ruler = model.showsRulers ? Rulers.thickness : 0
        let editingTile = model.observe { $0.tileEdit != nil }
        CanvasArea(model: model)
            .overlay(alignment: railTrailing ? .trailing : .leading) {
                if !compact {
                    ToolRail(model: model, trailing: $railTrailing)
                        .padding(12)
                        .padding(railTrailing ? .top : [.top, .leading], ruler)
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
                    if model.observe({ $0.isDrawingWithPen }) {
                        Button("Finish Path", systemImage: "checkmark") { model.editor.finishPenPath() }
                            .buttonStyle(.glassProminent)
                    }
                    GuidePill(model: model)
                    PathPickPill(model: model)
                    if model.showsToolOptions {
                        ToolOptionsBar(model: model)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                            .glassEffect()
                    }
                    if compact { ToolStrip(model: model) }
                }
                .padding(.horizontal, 12)
                .padding(.leading, ruler)
                .padding(.bottom, compact ? 4 : 12)
            }
            .overlay(alignment: .top) {
                ActionBar(model: model)
                    // Beside the name of the pattern being edited, or under
                    // it where there is no room.
                    .padding(.horizontal, editingTile && !compact ? 180 : 12)
                    .padding(.leading, compact ? ruler : 0)
                    .padding(.top, 8 + ruler + (editingTile && compact ? 52 : 0))
                    // Stays clear of the layers panel beside it.
                    .padding(.trailing, showLayers && !compact ? 372 : 0)
                    .animation(.snappy, value: showLayers)
            }
            // A floating panel where there is room, a sheet where there is not.
            .overlay { if !compact { layersPanel } }
            .sheet(isPresented: Binding(get: { showLayers && compact },
                                        set: { showLayers = $0 })) {
                LayersView(model: model)
                    .presentationDetents([.medium, .large])
            }
            .toolbar { toolbar }
            .toolbarRole(.editor)
            // Without a backing the bar takes its colours from the artwork
            // under it, and no longer matches the tool bar or stays legible.
            .toolbarBackground(Color(uiColor: .systemBackground), for: .navigationBar)
            .toolbarBackgroundVisibility(.visible, for: .navigationBar)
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
                    let margin: CGFloat = railTrailing ? 80 : 12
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
                            + (model.observe { $0.tileEdit != nil } ? 48 : 0))
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            .animation(.snappy, value: showLayers)
        }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        if compact { compactToolbar } else { fullToolbar }
    }

    /// The rest is on the tool strip.
    @ToolbarContentBuilder private var compactToolbar: some ToolbarContent {
        // A single item: iOS folds several into a menu, or drops some, when
        // it finds the bar too narrow.
        ToolbarItem(placement: .topBarTrailing) {
            HStack(spacing: 18) {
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
            .labelStyle(.iconOnly)
            .padding(.horizontal, 6)
        }
    }

    @ToolbarContentBuilder private var fullToolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarLeading) {
            CommandButtons(commands: CommandRegistry.history, model: model)
        }
        // Few enough buttons to stay visible on an 11-inch iPad in portrait.
        ToolbarItemGroup(placement: .topBarTrailing) {
            // What acts on a selection is in the bar that appears with one.
            Menu("Document", systemImage: "ellipsis") { documentMenu }
                .menuOrder(.fixed)
        }
        ToolbarSpacer(.fixed, placement: .topBarTrailing)
        ToolbarItemGroup(placement: .topBarTrailing) {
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
        ToolbarSpacer(.fixed, placement: .topBarTrailing)
        ToolbarItemGroup(placement: .topBarTrailing) {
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

    /// What concerns the drawing as a whole. Outline View has its own button
    /// on the tool bar, and zooming is a pinch away.
    @ViewBuilder private var documentMenu: some View {
        ActionMenuContent(menu: .overflow, model: model)
        Divider()
        CommandButtons(commands: CommandRegistry.view.filter { ["zoomFit", "zoomActual"].contains($0.id) },
                       model: model)
        Divider()
        submenu("Show", "eye", ["grid", "rulers", "showGuides", "isolate"])
        submenu("Snap", "dot.squareshape.split.2x2", ["snapGrid", "snapPoints", "snapEdges", "guides"])
        if model.observe({ $0.canRemoveGuides }) {
            CommandButtons(commands: CommandRegistry.guides, model: model)
        }
        Divider()
        Button("Document Settings…", systemImage: "gearshape") { model.sheet = .documentSettings }
    }

    /// View settings, ticked while they are on.
    private func submenu(_ title: LocalizedStringKey, _ symbol: String, _ ids: [String]) -> some View {
        Menu(title, systemImage: symbol) {
            ForEach(CommandRegistry.viewOptions.filter { ids.contains($0.id) }) { command in
                Toggle(isOn: Binding(get: { model.observe { isOn(command.id, $0.drawing.settings) } },
                                     set: { _ in command.perform(model) })) {
                    Text(command.title)
                }
            }
        }
    }

    private func isOn(_ id: String, _ settings: DrawingSettings) -> Bool {
        switch id {
        case "grid": settings.showGrid
        case "rulers": settings.rulersVisible
        case "showGuides": settings.showsGuides
        case "isolate": settings.isolateActiveLayer
        case "snapGrid": settings.snapToGrid
        case "snapPoints": settings.snapToPoints
        case "snapEdges": settings.snapToEdges
        case "guides": settings.dynamicGuides
        default: false
        }
    }
}

/// A compact bar of actions under the navigation bar, there while something
/// is selected.
///
/// With a selection tool it starts with Select Multiple: holding it makes taps
/// add to the selection or take away from it, and a short press locks that on.
private struct ActionBar: View {
    let model: EditorModel

    @State private var locked = false
    @State private var pressedAt: Date?
    @GestureState private var pressed = false

    var body: some View {
        let selected = model.observe { $0.actionBar != nil }
        // Tracing and the like have a bar of their own.
        let busy = model.observe { !$0.displayedSelection.isEmpty && $0.actionBar == nil }
        let drawing = model.observe { $0.isDrawingWithPen }
        let selecting = model.tool.selectsObjects
        // Stays while multiple selection is on, even with nothing selected.
        let shown = !busy && (pressed || locked || (selected && !drawing))
        ZStack {
            if shown {
                HStack(spacing: 0) {
                    // Outside the part that scrolls, so it is never out of reach.
                    if selecting {
                        multiSelect.padding(.leading, 4)
                        if selected { separator }
                    }
                    // Scrolls only where the window is too narrow for every button.
                    if selected {
                        ViewThatFits(in: .horizontal) {
                            row
                            ScrollView(.horizontal) { row }.scrollIndicators(.hidden)
                        }
                    }
                }
                .padding(.trailing, selected ? 0 : 4)
                .frame(height: 44)
                .clipShape(Capsule())
                // Solid and edged like the toolbar's buttons: glass alone
                // disappears over a white page.
                .background {
                    Capsule()
                        .fill(Color(uiColor: .secondarySystemGroupedBackground))
                        .shadow(color: .black.opacity(0.14), radius: 12, y: 3)
                }
                .overlay { Capsule().strokeBorder(Color(uiColor: .separator).opacity(0.6), lineWidth: 0.5) }
                .transition(.opacity)
            }
        }
        .animation(.snappy, value: shown)
        .onChange(of: pressed) { _, down in down ? press() : release() }
        .onChange(of: selecting) { _, selecting in
            if !selecting { set(locked: false) }
        }
    }

    private var multiSelect: some View {
        let on = pressed || locked
        let shape = Capsule()
        // A pointer with a plus: taps add to the selection.
        return HStack(alignment: .top, spacing: 0) {
            Image(systemName: "cursorarrow").font(.system(size: 17))
            Image(systemName: "plus").font(.system(size: 9, weight: .bold))
        }
            .foregroundStyle(on ? Color.white : Color.primary)
            .frame(width: 44, height: 36)
            .background(on ? Color.accentColor : .clear, in: shape)
            .contentShape(shape)
            .gesture(DragGesture(minimumDistance: 0).updating($pressed) { _, pressed, _ in pressed = true })
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Select Multiple")
            .accessibilityHint("Hold while tapping objects, or tap to keep on")
            .accessibilityAddTraits(locked ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { set(locked: !locked) }
            .help("Select Multiple")
    }

    private func press() {
        pressedAt = .now
        model.editor.addsToSelection = true
    }

    private func release() {
        let short = pressedAt.map { Date.now.timeIntervalSince($0) < 0.3 } ?? false
        set(locked: short ? !locked : locked)
    }

    private func set(locked: Bool) {
        self.locked = locked
        model.editor.addsToSelection = locked
    }

    /// The bar the editor says belongs to the selection, laid out as it says.
    private var row: some View {
        HStack(spacing: 2) {
            if let bar = model.observe({ $0.actionBar }) {
                let sections = model.observe { $0.sections(of: bar) }
                Each(Array(sections.enumerated()), id: \.offset) { index, section in
                    if index > 0 { separator }
                    Each(section, id: \.self) { item($0) }
                }
                Each(bar.submenus.filter { menu in model.observe { $0.offers(menu) } }, id: \.self) { menu($0) }
            }
        }
            .padding(.trailing, 6)
            .padding(.leading, model.tool.selectsObjects ? 0 : 6)
            .padding(.vertical, 4)
    }

    @ViewBuilder private func item(_ action: MenuAction) -> some View {
        let command = CommandRegistry.command(action)
        switch action {
        // The two kinds of point are words, lit for what the picked ones are.
        case .smoothAnchors:
            kind("Curve", .smoothAnchors, current: allCurves)
        case .cornerAnchors:
            let single = model.observe { $0.selection.nodes.count == 1 }
            kind("Corner", .cornerAnchors,
                 current: !allCurves && (single || model.observe { !$0.canPerform(.cornerAnchors) }))
        case .delete, .deleteAnchors:
            button(command).foregroundStyle(Color.red)
        case .textOnPath:
            button(command)
                .foregroundStyle(model.observe { $0.textAwaitingPath != nil } ? Color.accentColor : .primary)
        default:
            button(command)
        }
    }

    private var allCurves: Bool {
        model.observe { !$0.canPerform(.smoothAnchors) }
    }

    private func kind(_ title: LocalizedStringKey, _ command: Command, current: Bool) -> some View {
        Button {
            model.perform(command)
        } label: {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 14)
                .frame(height: 36)
                .background(current ? Color(uiColor: .tertiarySystemFill) : .clear, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(current ? .isSelected : [])
    }

    private var separator: some View {
        Rectangle()
            .fill(Color(uiColor: .separator))
            .frame(width: 1, height: 24)
            .padding(.horizontal, 7)
    }

    private func button(_ command: AppCommand) -> some View {
        Button {
            command.perform(model)
        } label: {
            icon(command.symbol)
        }
        .buttonStyle(.plain)
        .disabled(!command.isEnabled(model))
        .accessibilityLabel(Text(command.title))
        .help(Text(command.title))
    }

    private func menu(_ menu: ActionMenu) -> some View {
        Menu {
            ActionMenuContent(menu: menu, model: model)
        } label: {
            icon(menu.symbol)
        }
        .menuOrder(.fixed)
        .buttonStyle(.plain)
        .accessibilityLabel(Text(menu.title))
    }

    private func icon(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 17))
            .frame(width: 42, height: 36)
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
            icon
        }
        .accessibilityLabel(Text(title))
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
    @GestureState private var offset = CGSize.zero

    var body: some View {
        VStack(spacing: 4) {
            Capsule()
                .fill(.tertiary)
                .frame(width: 24, height: 5)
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

            ToolButtons(model: model)
            Divider().frame(width: 28).padding(.vertical, 2)
            OutlineButton(model: model)
        }
        .padding(6)
        .glassEffect(in: .rect(cornerRadius: 24))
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
                        Divider().frame(height: 28).padding(.horizontal, 2)
                        OutlineButton(model: model)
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
        .glassEffect()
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

private struct OutlineButton: View {
    let model: EditorModel

    /// Switches between the finished drawing and its bare outlines.
    var body: some View {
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
}

/// One button per group of tools, for its container to lay out.
private struct ToolButtons: View {
    let model: EditorModel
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
            .font(.title3)
            .frame(width: 44, height: 44)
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
