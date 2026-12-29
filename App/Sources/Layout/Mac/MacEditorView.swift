#if os(macOS)
import AppKit
import InkEditing
import InkModel
import SwiftUI
import UniformTypeIdentifiers

/// Pointer and keyboard first: tools in the window toolbar, layers on the
/// left, everything about the selection on the right.
struct MacEditorView: View {
    @Bindable var model: EditorModel
    let name: String

    @AppStorage("showInspector") private var showInspector = true
    @State private var importing = false

    var body: some View {
        NavigationSplitView {
            LayersView(model: model)
                .navigationSplitViewColumnWidth(min: 200, ideal: 240, max: 340)
        } detail: {
            CanvasArea(model: model)
                .safeAreaInset(edge: .bottom, spacing: 0) { statusBar }
                .inspector(isPresented: $showInspector) {
                    Inspector(model: model)
                        .inspectorColumnWidth(min: 240, ideal: 280, max: 360)
                }
        }
        .toolbar { toolbar }
        .frame(minWidth: 1100, minHeight: 600)
        .fileImporter(isPresented: $importing, allowedContentTypes: [.image, .svg, .compressedSVG, .plainText],
                      allowsMultipleSelection: true) { result in
            if case .success(let urls) = result {
                for url in urls { model.place(contentsOf: url) }
            }
        }
        .focusedSceneValue(\.importAction, ImportAction { importing = true })
    }

    private var statusBar: some View {
        HStack(spacing: 16) {
            GuidePill(model: model).controlSize(.small)
            PathPickPill(model: model).controlSize(.small)
            if model.showsToolOptions {
                ToolOptionsBar(model: model).controlSize(.small)
            } else {
                Text(model.tool.title).foregroundStyle(.secondary)
            }
            Spacer()
            if model.observe({ $0.isDrawingWithPen }) {
                Button("Finish Path") { model.editor.finishPenPath() }
            }
            Menu {
                CommandButtons(commands: CommandRegistry.view, model: model)
            } label: {
                Text(model.canvas.viewport.scale, format: .percent.precision(.fractionLength(0))).monospacedDigit()
            }
            .fixedSize()
        }
        .padding(.horizontal, 12)
        .frame(height: 30)
        .background(.bar)
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            HStack(spacing: 2) {
                ForEach(Array(ToolKind.groups.enumerated()), id: \.offset) { index, group in
                    MacToolButton(model: model, group: group)
                }
            }
        }
        ToolbarItemGroup(placement: .primaryAction) {
            OutlineToggle(model: model)
            Button("Import", systemImage: "photo.badge.plus") { importing = true }
                .help("Import a picture or drawing")
            Button("Export", systemImage: "square.and.arrow.up") { model.sheet = .export }
                .help("Export")
            Button("Inspector", systemImage: "sidebar.right") { showInspector.toggle() }
                .help("Show or hide the inspector")
        }
    }
}

private struct MacToolButton: View {
    let model: EditorModel
    let group: [ToolKind]
    @State private var chosen: ToolKind?

    var body: some View {
        let selected = group.contains(model.tool)
        let shown = selected ? model.tool : chosen ?? group[0]
        Group {
            if group.count == 1 {
                Button { model.tool = shown } label: { shown.icon }
            } else {
                Menu {
                    ForEach(group, id: \.self) { tool in
                        Button { model.tool = tool } label: {
                            Label { Text(tool.title) } icon: { tool.icon }
                        }
                    }
                } label: {
                    shown.icon
                } primaryAction: {
                    model.tool = shown
                }
            }
        }
        .background(selected ? Color.accentColor.opacity(0.3) : .clear, in: RoundedRectangle(cornerRadius: 6))
        .help(shown.helpText)
        .accessibilityLabel(Text(shown.title))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .onChange(of: model.tool) { _, tool in
            if group.contains(tool) { chosen = tool }
        }
    }
}

extension ToolKind {
    /// The tool's name with its shortcut letter, for tooltips.
    var helpText: Text {
        guard let key else { return Text(title) }
        return Text("\(String(localized: title)) (\(key.uppercased()))")
    }
}

private struct Inspector: View {
    let model: EditorModel

    var body: some View {
        NavigationStack {
            Form {
                Section("Fill") { FillInspector(model: model) }
                Section("Stroke") { StrokeInspector(model: model) }
                Section("Appearance") { AppearanceInspector(model: model) }
                Section { EffectsInspector(model: model) }
                Section("Shadow") { ShadowInspector(model: model) }
                Section("Text") { TextInspector(model: model) }
                Section("Arrange") { ArrangeInspector(model: model) }
            }
            .formStyle(.grouped)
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
        let groups = model.observe { editor in
            let menus: [ActionMenu] = editor.actionBar == .pointBar ? [.pointBar, .pointArrange] : [.context]
            return menus.flatMap { editor.sections(of: $0) }
        }.map(CommandRegistry.make)
        for group in groups {
            if menu.numberOfItems > 0 { menu.addItem(.separator()) }
            for command in group {
                let item = ActionMenuItem(title: String(localized: command.title)) { command.perform(model) }
                item.image = NSImage(systemSymbolName: command.symbol, accessibilityDescription: nil)
                item.isEnabled = command.isEnabled(model)
                menu.addItem(item)
            }
        }
        return menu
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
