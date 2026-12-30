import SwiftUI

@main
struct LibrePathApp: App {
    #if os(macOS)
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    #endif

    init() {
        FontLibrary.registerAll()
        #if os(iOS)
        SampleDrawings.installOnce()
        #endif
    }

    var body: some Scene {
        #if os(macOS)
        WelcomeScene()
        #endif
        DocumentGroup(newDocument: { LibrePathDocument(drawing: Preferences.newDrawing()) }) { configuration in
            EditorScreen(document: configuration.document, fileURL: configuration.fileURL)
        }
        .commands {
            LibrePathCommands()
            #if os(macOS)
            CommandGroup(before: .windowList) {
                WelcomeButton()
            }
            CommandGroup(replacing: .help) {
                Link("LibrePath on GitHub", destination: URL(string: "https://github.com/salernoelia/librepath")!)
            }
            #endif
        }
        #if os(macOS)
        .defaultSize(width: 1280, height: 820)
        #endif
        #if os(macOS)
        Settings { SettingsView() }
        #endif
    }
}

extension FocusedValues {
    /// The editor of the frontmost window, for the menu bar.
    @Entry var editorModel: EditorModel?
    @Entry var importAction: ImportAction?
    #if os(macOS)
    @Entry var panels: PanelSwitches?
    #endif
}

struct ImportAction {
    let run: () -> Void
}

/// The menu bar on the Mac and on iPad.
struct LibrePathCommands: Commands {
    @FocusedValue(\.editorModel) private var model
    @FocusedValue(\.importAction) private var importAction
    #if os(macOS)
    @Environment(\.newDocument) private var newDocument
    @FocusedValue(\.panels) private var panels
    #endif

    var body: some Commands {
        #if os(macOS)
        CommandGroup(after: .newItem) {
            Menu("Open Sample") {
                ForEach(SampleDrawings.all, id: \.self) { url in
                    Button(SampleDrawings.name(of: url)) {
                        guard let drawing = SampleDrawings.drawing(at: url) else { return }
                        newDocument({ LibrePathDocument(drawing: drawing) })
                    }
                    .help(Text(Tip.openSample.use))
                }
            }
        }
        #endif
        CommandGroup(replacing: .undoRedo) {
            CommandButtons(commands: CommandRegistry.history, model: model, withShortcuts: true)
        }
        CommandGroup(replacing: .pasteboard) {
            CommandButtons(commands: CommandRegistry.pasteboard, model: model, withShortcuts: true)
            Divider()
            CommandMenuContent(groups: [CommandRegistry.duplication, CommandRegistry.selection], model: model,
                               withShortcuts: true)
        }
        CommandGroup(after: .importExport) {
            Button("Import Picture or Drawing…") { importAction?.run() }
                .keyboardShortcut("i", modifiers: [.command, .shift])
                .disabled(importAction == nil)
                .help(Text(Tip.importFile.use))
            Button("Export…") { model?.sheet = .export }
                .keyboardShortcut("e", modifiers: [.command, .shift])
                .disabled(model == nil)
                .help(Text(Tip.exportButton.use))
        }
        CommandGroup(replacing: .printItem) {
            Button("Print…") { model?.printDrawing() }
                .keyboardShortcut("p")
                .disabled(model == nil)
                .help(Text(Tip.printDrawing.use))
        }
        CommandMenu("Object") {
            CommandMenuContent(groups: [CommandRegistry.object, CommandRegistry.effects], model: model, withShortcuts: true)
        }
        CommandMenu("Arrange") {
            CommandMenuContent(groups: CommandGroups.arrange, model: model, withShortcuts: true)
        }
        CommandMenu("Path") {
            CommandMenuContent(groups: CommandGroups.path, model: model, withShortcuts: true)
        }
        CommandMenu("Color") {
            CommandMenuContent(groups: CommandGroups.color, model: model, withShortcuts: true)
        }
        CommandGroup(after: .toolbar) {
            #if os(macOS)
            Button("Search Tools and Actions…") { panels?.palette.wrappedValue.toggle() }
                .keyboardShortcut("k")
                .disabled(panels == nil)
                .help(Text(Tip.searchCommands.use))
            Divider()
            Toggle("Inspector", isOn: panels?.inspector ?? .constant(false))
                .keyboardShortcut("i", modifiers: [.command, .option])
                .disabled(panels == nil)
                .help(Text(Tip.inspectorPanel.use))
            Toggle("Layers", isOn: panels?.layers ?? .constant(false))
                .keyboardShortcut("l", modifiers: [.command, .option])
                .disabled(panels == nil)
                .help(Text(Tip.layersPanel.use))
            Divider()
            #endif
            CommandMenuContent(groups: [CommandRegistry.view, CommandRegistry.viewOptions, CommandRegistry.guides], model: model,
                               withShortcuts: true)
            Divider()
            Button("Document Settings…") { model?.sheet = .documentSettings }
                .keyboardShortcut("p", modifiers: [.command, .shift])
                .disabled(model == nil)
                .help(Text(Tip.documentSettings.use))
        }
    }
}
