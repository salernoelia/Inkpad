import SwiftUI

@main
struct LibrePathApp: App {
    init() {
        FontLibrary.registerAll()
        #if os(iOS)
        SampleDrawings.installOnce()
        #endif
    }

    var body: some Scene {
        DocumentGroup(newDocument: { LibrePathDocument() }) { configuration in
            EditorScreen(document: configuration.document, fileURL: configuration.fileURL)
        }
        .commands { LibrePathCommands() }
        #if os(macOS)
        // Room for the sidebar, the inspector and every tool in the toolbar.
        .defaultSize(width: 1280, height: 820)
        #endif
    }
}

extension FocusedValues {
    /// The editor of the frontmost window, for the menu bar.
    @Entry var editorModel: EditorModel?
    @Entry var importAction: ImportAction?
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
            Button("Export…") { model?.sheet = .export }
                .keyboardShortcut("e", modifiers: [.command, .shift])
                .disabled(model == nil)
        }
        CommandGroup(replacing: .printItem) {
            Button("Print…") { model?.printDrawing() }
                .keyboardShortcut("p")
                .disabled(model == nil)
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
            CommandMenuContent(groups: [CommandRegistry.view, CommandRegistry.viewOptions, CommandRegistry.guides], model: model,
                               withShortcuts: true)
            Divider()
            Button("Document Settings…") { model?.sheet = .documentSettings }
                .keyboardShortcut("p", modifiers: [.command, .shift])
                .disabled(model == nil)
        }
    }
}
