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
                    GuidePill(model: model)
                    PathPickPill(model: model)
                    if model.showsToolOptions {
                        ToolOptionsBar(model: model)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                            .glassEffect()
                    }
                }
                .padding(.bottom, 12)
            }
            .overlay(alignment: .top) {
                ActionBar(model: model)
                    .padding(.horizontal, 12)
                    .padding(.top, 8)
                    // Stays clear of the layers panel beside it.
                    .padding(.trailing, showLayers && widthClass != .compact ? 372 : 0)
                    .animation(.snappy, value: showLayers)
            }
            // A floating panel where there is room, a sheet where there is not.
            .overlay { if widthClass != .compact { layersPanel } }
            .sheet(isPresented: Binding(get: { showLayers && widthClass == .compact },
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
                    let layers = CGFloat(model.observe { $0.drawing.layers.count })
                    let height = min(max(layers * 56 + 200, 340), space.size.height * 0.7)
                    LayersView(model: model)
                        .scrollContentBackground(.hidden)
                        .frame(width: min(360, space.size.width - margin - 12),
                               height: min(height, space.size.height - 24))
                        .background(.regularMaterial, in: shape)
                        .clipShape(shape)
                        .shadow(color: .black.opacity(0.18), radius: 16, y: 6)
                        .padding(.trailing, margin)
                        .padding(.top, 12)
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            .animation(.snappy, value: showLayers)
        }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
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

    /// What concerns the drawing as a whole. Outline View has its own button
    /// on the tool bar, and zooming is a pinch away.
    @ViewBuilder private var documentMenu: some View {
        CommandButtons(commands: Array(CommandRegistry.selection.prefix(2)), model: model)
        Divider()
        CommandButtons(commands: CommandRegistry.view.filter { ["zoomFit", "zoomActual"].contains($0.id) },
                       model: model)
        Divider()
        submenu("Show", "eye", ["grid", "rulers", "isolate"])
        submenu("Snap", "dot.squareshape.split.2x2", ["snapGrid", "snapPoints", "snapEdges", "guides"])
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
        let selected = model.observe { !$0.displayedSelection.isEmpty }
        let drawing = model.observe { $0.isDrawingWithPen }
        let selecting = model.tool.isSelection
        // Stays while multiple selection is on, even with nothing selected.
        let shown = pressed || locked || (selected && !drawing)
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

    private var row: some View {
        HStack(spacing: 2) {
            // With points picked, the bar is about them and not their object.
            if model.observe({ !$0.selection.nodes.isEmpty }) {
                pointActions
            } else {
                selectionActions
            }
        }
            .padding(.trailing, 6)
            .padding(.leading, model.tool.isSelection ? 0 : 6)
            .padding(.vertical, 4)
    }

    @ViewBuilder private var selectionActions: some View {
        let booleans = CommandRegistry.booleans
        let object = CommandRegistry.object
        let pasteboard = CommandRegistry.pasteboard
        // These combine objects, so they wait for a second one.
        if model.observe({ $0.displayedSelection.count > 1 }) {
            // Unite, subtract, intersect, exclude and cut, in that order.
            ForEach([0, 2, 1, 3, 4], id: \.self) { button(booleans[$0]) }
            separator
        }
        if model.observe({ $0.canPlaceTextOnPath }) {
            button(CommandRegistry.text[0])
                .foregroundStyle(model.observe { $0.textAwaitingPath != nil } ? Color.accentColor : .primary)
            separator
        }
        button(pasteboard[1])
        button(pasteboard[2])
        button(CommandRegistry.duplication[0])
        button(pasteboard[3])
            .foregroundStyle(pasteboard[3].isEnabled(model) ? Color.red : Color.secondary)
        separator
        ForEach(object.prefix(2).filter { $0.isEnabled(model) }) { button($0) }
        menu("Arrange", "square.3.layers.3d",
             [CommandRegistry.stacking, CommandRegistry.alignment, CommandRegistry.distribution])
        moreMenu
    }

    /// The rest of what applies to the selection; what does not is left out.
    private var moreMenu: some View {
        Menu {
            let duplication = Array(CommandRegistry.duplication.dropFirst())
            CommandMenuContent(groups: applicable([[CommandRegistry.pasteboard[0]], duplication,
                                                   Array(CommandRegistry.object.dropFirst(2))]), model: model)
            Divider()
            // Those that act on picked points are in the bar for points.
            submenu("Path", "point.topleft.down.to.point.bottomright.curvepath",
                    CommandRegistry.path.filter { ["addAnchors", "join", "reverse", "outlineStroke"].contains($0.id) })
            // Type on a path has its own button in the bar.
            submenu("Text", "textformat", Array(CommandRegistry.text.dropFirst()))
            submenu("Color", "paintpalette", CommandRegistry.color)
        } label: {
            icon("ellipsis")
        }
        .menuOrder(.fixed)
        .buttonStyle(.plain)
        .accessibilityLabel("More")
    }

    private func applicable(_ groups: [[AppCommand]]) -> [[AppCommand]] {
        groups.map { $0.filter { $0.isEnabled(model) } }.filter { !$0.isEmpty }
    }

    @ViewBuilder private func submenu(_ title: LocalizedStringKey, _ symbol: String, _ commands: [AppCommand]) -> some View {
        let commands = commands.filter { $0.isEnabled(model) }
        if !commands.isEmpty {
            Menu(title, systemImage: symbol) { CommandButtons(commands: commands, model: model) }
        }
    }

    @ViewBuilder private var pointActions: some View {
        // Lit for what the picked points are now.
        let smooth = model.observe { !$0.canPerform(.smoothAnchors) }
        let single = model.observe { $0.selection.nodes.count == 1 }
        let corner = !smooth && (single || model.observe { !$0.canPerform(.cornerAnchors) })
        kind("Curve", .smoothAnchors, current: smooth)
        kind("Corner", .cornerAnchors, current: corner)
        separator
        if model.observe({ $0.selection.nodes.count == 1 }) {
            button(point("insertAnchor"))
            button(point("splitAtAnchor"))
        }
        button(point("deleteAnchors"))
            .foregroundStyle(Color.red)
    }

    private func point(_ id: String) -> AppCommand {
        CommandRegistry.path.first { $0.id == id }!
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

    private func menu(_ title: LocalizedStringKey, _ symbol: String, _ groups: [[AppCommand]]) -> some View {
        Menu {
            CommandMenuContent(groups: groups, model: model)
        } label: {
            icon(symbol)
        }
        .menuOrder(.fixed)
        .buttonStyle(.plain)
        .accessibilityLabel(Text(title))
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
    /// The variant last used in each group.
    @State private var chosen: [Int: ToolKind] = [:]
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
