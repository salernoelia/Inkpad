#if os(macOS)
import AppKit
import InkCanvas
import InkEditing
import InkModel
import SwiftUI
import UniformTypeIdentifiers

/// The page fills the window, and what is used on it floats above: tools on the left, what is
/// selected and the layers on the right.
struct MacEditorView: View {
    @Bindable var model: EditorModel
    let name: String

    @AppStorage("showInspector") private var showInspector = true
    @AppStorage("showLayers") private var showLayers = true
    @AppStorage(Preferences.showsActionBar) private var showsActionBar = true
    @State private var importing = false
    @State private var showsPalette = false
    @Environment(\.openWindow) private var openWindow
    @State private var bottomHeight: CGFloat = 0

    private static let margin: CGFloat = 10

    var body: some View {
        let ruler = model.showsRulers ? Rulers.thickness : 0
        let hasPill = model.isFocused || model.observe { $0.tileEdit != nil }
        let left = ruler + ToolColumn.width + Self.margin * 2
        let right = showInspector || showLayers ? SidePanels.width + Self.margin * 2 : Self.margin
        CanvasArea(model: model, pillInset: right)
            .overlay(alignment: .topLeading) {
                // Level with the panels across from it.
                ToolColumn(model: model)
                    .environment(\.tooltipEdge, .trailing)
                    .padding(.leading, Self.margin + ruler)
                    .padding(.top, ruler + 2)
            }
            .overlay(alignment: .trailing) {
                SidePanels(model: model, showInspector: showInspector, showLayers: showLayers)
                    .environment(\.tooltipEdge, .leading)
                    .padding([.trailing, .bottom], Self.margin)
                    .padding(.top, ruler + 2)
            }
            .overlay(alignment: .bottom) {
                VStack(spacing: 8) {
                    GuidePill(model: model)
                    PathPickPill(model: model)
                    if model.showsToolOptions {
                        ToolOptionsBar(model: model)
                            .controlSize(.small)
                            .padding(5)
                            .themedGlass()
                    }
                }
                .environment(\.tooltipEdge, .top)
                .padding(.leading, left)
                .padding(.trailing, right)
                .padding(.bottom, Self.margin + 2)
                .onGeometryChange(for: CGFloat.self, of: \.size.height) { bottomHeight = $0 }
            }
            .overlay {
                if showsActionBar {
                    ActionBar(model: model, margins: EdgeInsets(
                        top: 8 + ruler + (hasPill ? 40 : 0), leading: left, bottom: bottomHeight + 8, trailing: right))
                        .environment(\.tooltipEdge, .top)
                }
            }
            // Theirs would show through the palette.
            .environment(\.tooltipsHidden, showsPalette)
            .overlay {
                if showsPalette {
                    CommandPalette(model: model, extras: extras) {
                        withAnimation(.snappy(duration: 0.12)) { showsPalette = false }
                    }
                }
            }
            .onGeometryChange(for: CGFloat.self, of: \.safeAreaInsets.top) { top in
                model.canvas.fitInsets = ViewInsets(top: top, leading: left, trailing: right)
            }
            .onChange(of: [left, right]) { model.canvas.fitInsets.leading = left; model.canvas.fitInsets.trailing = right }
            .toolbar { toolbar }
            // The welcome window is out of the way once there is a drawing, however it was opened.
            .onAppear {
                WelcomeScene.openWindow = openWindow
                WelcomeScene.close()
            }
            // Rulers hang from a solid bar.
            .toolbarBackgroundVisibility(ruler > 0 ? .visible : .hidden, for: .windowToolbar)
            .frame(minWidth: 860, minHeight: 560)
            .fileImporter(isPresented: $importing, allowedContentTypes: [.image, .svg, .compressedSVG, .plainText],
                          allowsMultipleSelection: true) { result in
                if case .success(let urls) = result {
                    for url in urls { model.place(contentsOf: url) }
                }
            }
            .focusedSceneValue(\.importAction, ImportAction { importing = true })
            .focusedSceneValue(\.panels, PanelSwitches(
                inspector: $showInspector, layers: $showLayers, palette: $showsPalette.animation(.snappy(duration: 0.16))))
    }

    private var extras: [CommandPalette.Extra] {
        [
            .init(id: "import", title: "Import Picture or Drawing…", symbol: "photo.badge.plus", shortcut: "⇧⌘I") {
                importing = true
            },
            .init(id: "export", title: "Export…", symbol: "square.and.arrow.up", shortcut: "⇧⌘E") {
                model.sheet = .export
            },
            .init(id: "print", title: "Print…", symbol: "printer", shortcut: "⌘P") { model.printDrawing() },
            .init(id: "document", title: "Document Settings…", symbol: "doc.badge.gearshape", shortcut: "⇧⌘P") {
                model.sheet = .documentSettings
            },
            .init(id: "inspector", title: "Inspector", symbol: "slider.horizontal.3", shortcut: "⌥⌘I",
                  isOn: showInspector) { showInspector.toggle() },
            .init(id: "layers", title: "Layers", symbol: "square.3.layers.3d", shortcut: "⌥⌘L", isOn: showLayers) {
                showLayers.toggle()
            },
        ]
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            Menu {
                CommandButtons(commands: CommandRegistry.view, model: model)
            } label: {
                Text(model.canvas.zoomScale, format: .percent.precision(.fractionLength(0)))
                    .monospacedDigit()
                    .frame(minWidth: 40)
            }
            .help(Tip.zoomMenu.help)
            Menu("View Options", systemImage: "eye") {
                CommandMenuContent(groups: [CommandRegistry.viewOptions, CommandRegistry.guides], model: model)
                Divider()
                Button("Document Settings…") { model.sheet = .documentSettings }
                    .help(Tip.documentSettings.help)
            }
            .help(Tip.viewMenu.help)
        }
        ToolbarSpacer(.fixed)
        ToolbarItemGroup(placement: .primaryAction) {
            Button("Import", systemImage: "photo.badge.plus") { importing = true }
                .help(Tip.importButton.help)
            Button("Export", systemImage: "square.and.arrow.up") { model.sheet = .export }
                .help(Tip.exportButton.help)
        }
        ToolbarSpacer(.fixed)
        ToolbarItemGroup(placement: .primaryAction) {
            Toggle("Layers", systemImage: "square.3.layers.3d", isOn: $showLayers)
                .help(Tip.layersPanel.help)
            Toggle("Inspector", systemImage: "slider.horizontal.3", isOn: $showInspector)
                .help(Tip.inspectorPanel.help)
        }
    }
}

/// The tools in a column beside the page. Holding one, or a right click, shows its variants.
private struct ToolColumn: View {
    static let width: CGFloat = side + 10
    private static let side: CGFloat = 30

    let model: EditorModel
    /// The variant last used in each group.
    @State private var chosen: [Int: ToolKind] = [:]

    var body: some View {
        VStack(spacing: 1) {
            ForEach(Array(ToolKind.groups.enumerated()), id: \.offset) { index, group in
                let selected = group.contains(model.tool)
                let shown = selected ? model.tool : chosen[index] ?? group[0]
                ToolButton(model: model, group: group, shown: shown, selected: selected, side: Self.side)
            }
        }
        .padding(5)
        .themedGlass(cornerRadius: 14)
        .onChange(of: model.tool) { _, tool in
            if let index = ToolKind.groups.firstIndex(where: { $0.contains(tool) }) { chosen[index] = tool }
        }
    }
}

private struct ToolButton: View {
    let model: EditorModel
    let group: [ToolKind]
    let shown: ToolKind
    let selected: Bool
    let side: CGFloat
    @State private var choosing = false
    @State private var held = false

    var body: some View {
        Button {
            // The click that ends a long press has done its work.
            if held { held = false } else { model.tool = shown }
        } label: {
            shown.icon
                .font(.system(size: 14))
                .frame(width: side, height: side)
                .foregroundStyle(selected ? Color.white : .primary)
                .background(selected ? Color.accentColor : .clear, in: .rect(cornerRadius: 9))
                .overlay(alignment: .bottomTrailing) {
                    if group.count > 1 {
                        // The usual sign that there is more behind a tool.
                        Corner().fill(selected ? AnyShapeStyle(.white.opacity(0.8)) : AnyShapeStyle(.secondary))
                            .frame(width: 4, height: 4)
                            .padding(5)
                    }
                }
        }
        .buttonStyle(HoverButtonStyle(cornerRadius: 9))
        .simultaneousGesture(LongPressGesture(minimumDuration: 0.3).onEnded { _ in
            guard group.count > 1 else { return }
            held = true
            choosing = true
        })
        .contextMenu {
            if group.count > 1 { ForEach(group, id: \.self) { item($0) } }
        }
        .popover(isPresented: $choosing, arrowEdge: .trailing) { variants }
        .onChange(of: choosing) { if !choosing { held = false } }
        .tooltip(shown.tip)
        .accessibilityLabel(Text(shown.title))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func item(_ tool: ToolKind) -> some View {
        Button { model.tool = tool } label: {
            Label { Text(tool.title) } icon: { tool.icon }
        }
        .help(tool.tip.use)
    }

    private var variants: some View {
        VStack(spacing: 0) {
            ForEach(group, id: \.self) { tool in
                Button {
                    model.tool = tool
                    choosing = false
                } label: {
                    HStack(spacing: 8) {
                        tool.icon.frame(width: 20)
                        Text(tool.title)
                        Spacer(minLength: 24)
                        if let key = tool.key { Text(verbatim: key.uppercased()).foregroundStyle(.tertiary) }
                    }
                    .foregroundStyle(tool == model.tool ? Color.accentColor : .primary)
                    .padding(.horizontal, 8)
                    .frame(height: 26)
                    .contentShape(Rectangle())
                }
                .buttonStyle(HoverButtonStyle(cornerRadius: 6))
                .tooltip(tool.tip)
            }
        }
        .fixedSize()
        .padding(6)
    }
}

private struct Corner: Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: CGPoint(x: rect.maxX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
            path.closeSubpath()
        }
    }
}

/// The panels of the frontmost window, for the View menu.
struct PanelSwitches {
    let inspector: Binding<Bool>
    let layers: Binding<Bool>
    let palette: Binding<Bool>
}

/// What is selected above, as tall as what is in it. The layers below have the rest.
private struct SidePanels: View {
    static let width: CGFloat = 268

    let model: EditorModel
    let showInspector: Bool
    let showLayers: Bool
    @State private var needed: CGFloat = 400

    var body: some View {
        GeometryReader { space in
            let layers = CGFloat(model.observedDrawing.workingLayers.count)
            // The rows, and what stands above and below them.
            let leastLayers = min(layers * 34 + 122, max(200, space.size.height * 0.4))
            VStack(spacing: 10) {
                if showInspector {
                    ScrollView {
                        Inspector(model: model)
                            .frame(width: Self.width)
                            .onGeometryChange(for: CGFloat.self, of: \.size.height) { needed = $0 }
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .scrollIndicators(.never)
                    .frame(height: showLayers ? min(needed, max(0, space.size.height - leastLayers - 10)) : nil)
                    .frame(maxHeight: needed)
                    .panel()
                    .transition(.move(edge: .trailing).combined(with: .opacity))
                }
                if showLayers {
                    LayersView(model: model)
                        .frame(maxHeight: .infinity)
                        .panel()
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }
            .frame(width: Self.width)
        }
        .frame(width: Self.width)
        .animation(.snappy, value: [showInspector, showLayers])
    }
}

private extension View {
    func panel() -> some View {
        clipShape(.rect(cornerRadius: 18)).themedGlass(cornerRadius: 18)
    }
}

/// Only what applies to the selection.
private struct Inspector: View {
    let model: EditorModel

    var body: some View {
        let selected = model.observe { $0.selectedElements }
        let text = model.style.hasText || model.tool == .text
        let painted = selected.isEmpty || selected.contains { if case .image = $0.content { false } else { true } }
        VStack(spacing: 0) {
            // Without a selection the panel is about what will be drawn next.
            Text(title(of: selected))
                .font(.system(size: 13, weight: .semibold))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 14)
                .padding(.top, 13)
                .padding(.bottom, selected.isEmpty ? 0 : 10)
            if !selected.isEmpty {
                VStack(spacing: 10) {
                    FrameInspector(model: model)
                    ArrangeInspector(model: model)
                }
                .inspectorSection(top: 0)
            }
            if text { InspectorSection("Text", id: "text") { TextInspector(model: model) } }
            if painted {
                InspectorSection("Fill", id: "fill") { FillInspector(model: model) }
                InspectorSection("Stroke", id: "stroke") { StrokeInspector(model: model) }
            }
            InspectorSection("Appearance", id: "appearance") { AppearanceInspector(model: model) }
            // These two carry their titles themselves.
            if !selected.isEmpty { EffectsInspector(model: model).inspectorSection() }
            ShadowInspector(model: model).inspectorSection(last: true)
        }
    }

    private func title(of elements: [Element]) -> LocalizedStringKey {
        guard let first = elements.first else { return "New Objects" }
        guard elements.count == 1 else { return "\(elements.count) Objects" }
        return switch first.content {
        case .path: "Path"
        case .compoundPath: "Compound Path"
        case .text, .textOnPath: "Text"
        case .image: "Image"
        case .group: "Group"
        case .replica(let replicator, _): replicator.isSymmetry ? "Mirror" : "Repeat"
        }
    }
}

private struct InspectorSection<Content: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder let content: Content
    @AppStorage private var expanded: Bool

    init(_ title: LocalizedStringKey, id: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
        _expanded = AppStorage(wrappedValue: true, "inspector.\(id)")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Panel.spacing) {
            Button { withAnimation(.snappy(duration: 0.2)) { expanded.toggle() } } label: {
                HStack {
                    Text(title).font(Panel.title)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(expanded ? Text("Expanded") : Text("Collapsed"))
            if expanded { content }
        }
        .inspectorSection()
    }
}

private extension View {
    func inspectorSection(top: CGFloat = 12, last: Bool = false) -> some View {
        VStack(spacing: 0) {
            padding(.horizontal, 14).padding(.top, top).padding(.bottom, last ? 14 : 12)
            if !last { Divider().opacity(0.6).padding(.horizontal, 14) }
        }
    }
}

/// The right-click menu on the canvas.
@MainActor
enum ContextMenu {
    static func menu(for model: EditorModel) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        // With points picked, the right click is about them.
        let bar = model.editor.actionBar
        fill(menu, with: bar == .pointBar ? [.pointBar] : [.context], model: model)
        let submenus: [ActionMenu] = switch bar {
        case .pointBar: [.pointArrange, .pointMore]
        case .objectBar, .pathBar: [.arrange, .path, .text, .effects, .color]
        default: []
        }
        let offered = submenus.filter(model.editor.offers)
        if !offered.isEmpty { menu.addItem(.separator()) }
        for submenu in offered {
            let item = NSMenuItem(title: String(localized: submenu.title), action: nil, keyEquivalent: "")
            item.image = NSImage(systemSymbolName: submenu.symbol, accessibilityDescription: nil)
            item.toolTip = String(localized: submenu.use)
            let content = NSMenu()
            content.autoenablesItems = false
            fill(content, with: [submenu], model: model)
            item.submenu = content
            menu.addItem(item)
        }
        return menu
    }

    private static func fill(_ menu: NSMenu, with menus: [ActionMenu], model: EditorModel) {
        for group in menus.flatMap(model.editor.sections).map(CommandRegistry.make) {
            if menu.numberOfItems > 0 { menu.addItem(.separator()) }
            for command in group {
                let item = ActionMenuItem(title: String(localized: command.title)) { command.perform(model) }
                item.image = NSImage(systemSymbolName: command.symbol, accessibilityDescription: nil)
                item.isEnabled = command.isEnabled(model)
                item.toolTip = command.use.map { String(localized: $0) }
                menu.addItem(item)
            }
        }
    }
}

private final class ActionMenuItem: NSMenuItem {
    private let handler: @MainActor () -> Void

    init(title: String, handler: @escaping @MainActor () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(run), keyEquivalent: "")
        target = self
    }

    required init(coder: NSCoder) { fatalError("not used") }

    /// AppKit sends menu actions on the main thread.
    @objc private func run() {
        let handler = handler
        MainActor.assumeIsolated { handler() }
    }
}
#endif
