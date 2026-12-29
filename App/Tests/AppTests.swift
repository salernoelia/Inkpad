import InkCanvas
import InkEditing
import InkFiles
import InkGeometry
import InkModel
import SwiftUI
import Testing
@testable import LibrePath

@MainActor private func makeModel() -> EditorModel {
    let model = EditorModel(document: LibrePathDocument())
    model.canvas.setViewSize(Size2(1000, 800))
    return model
}

@MainActor private func elements(_ model: EditorModel) -> [Element] {
    model.document.drawing.layers.flatMap(\.elements)
}

/// Drags on the canvas in view coordinates, as a finger would.
@MainActor private func drag(_ model: EditorModel, from: Vec2, to: Vec2) {
    model.canvas.pointer(.began, at: from, tapCount: 1, modifiers: [], pressure: 1, device: .touch)
    model.canvas.pointer(.moved, at: to, tapCount: 1, modifiers: [], pressure: 1, device: .touch)
    model.canvas.pointer(.ended, at: to, tapCount: 1, modifiers: [], pressure: 1, device: .touch)
}

@MainActor @Suite struct CommandTests {
    @Test func identifiersAreUnique() {
        let ids = CommandRegistry.all.map(\.id)
        #expect(Set(ids).count == ids.count)
    }

    @Test func shortcutsDoNotClash() {
        let shortcuts = CommandRegistry.all.compactMap { command in
            command.shortcut.map { "\($0.modifiers.rawValue)-\($0.key.character)" }
        }
        #expect(Set(shortcuts).count == shortcuts.count)
    }

    @Test func commandDDuplicates() throws {
        let command = try #require(CommandRegistry.all.first {
            $0.shortcut?.key == "d" && $0.shortcut?.modifiers == .command
        })
        let model = makeModel()
        model.tool = .rectangle
        drag(model, from: Vec2(200, 200), to: Vec2(400, 400))
        command.perform(model)
        #expect(elements(model).count == 2)
    }

    #if os(macOS)
    @Test func thePaletteFindsTheBestFirst() {
        func item(_ title: String, enabled: Bool = true) -> PaletteItem {
            PaletteItem(id: title, title: title, group: "", icon: Image(systemName: "star"), isEnabled: enabled) {}
        }
        let items = [item("Send to Back"), item("Unite", enabled: false), item("Bring to Front"), item("Group"),
                     item("Ungroup"), item("Spiegeln über Ecke")]
        func find(_ query: String) -> [String] { PaletteSearch.matches(query, in: items).map(\.title) }
        #expect(find("group") == ["Group", "Ungroup"])
        #expect(find("btf") == ["Bring to Front"])
        #expect(find("front bring") == ["Bring to Front"])
        #expect(find("UBER") == ["Spiegeln über Ecke"])
        // What cannot be done now is found, but last, and is no suggestion.
        #expect(find("un") == ["Ungroup", "Unite"])
        #expect(!find("").contains("Unite"))
        #expect(find("xyz").isEmpty)
    }
    #endif

    @Test func toolLettersDoNotClash() {
        let keys = ToolKind.allCases.compactMap(\.key)
        #expect(Set(keys).count == keys.count)
    }

    @Test func everyToolIsReachable() {
        #expect(Set(ToolKind.groups.flatMap { $0 }) == Set(ToolKind.allCases))
    }

    @Test func everySymbolExists() {
        let names = CommandRegistry.all.map(\.symbol)
            // These two bring their own pictures.
            + ToolKind.allCases.filter { $0 != .pen && $0 != .directSelect }.map(\.symbol)
            + Effect.Kind.Template.allCases.map(\.symbol)
            + ["grid", "lineweight", "dice", "octagon", "waveform", "angle"]
        for name in names {
            #if os(macOS)
            #expect(NSImage(systemSymbolName: name, accessibilityDescription: nil) != nil, "\(name)")
            #else
            #expect(UIImage(systemName: name) != nil, "\(name)")
            #endif
        }
    }

    @Test func aWarpIsSetUpAndKept() {
        let model = makeModel()
        model.tool = .rectangle
        drag(model, from: Vec2(400, 300), to: Vec2(600, 400))
        model.tool = .warp
        #expect(model.showsToolOptions)
        model.chooseWarp(.flag, animated: false)
        #expect(elements(model).last?.effects == nil)
        #expect(model.canvas.handle(.enter, shift: false))
        #expect(model.tool == .select)
        #expect(elements(model).last?.effects?.effects.map(\.kind) == [.warp(Warp(.flag, bend: 0.5))])
        model.tool = .warp
        model.chooseWarp(.arc, animated: false)
        #expect(model.canvas.handle(.escape, shift: false))
        #expect(elements(model).last?.effects?.effects.map(\.kind) == [.warp(Warp(.flag, bend: 0.5))])
    }

    @Test func commandsFollowTheSelection() {
        let model = makeModel()
        let group = CommandRegistry.command(.group)
        #expect(!group.isEnabled(model))
        model.tool = .rectangle
        drag(model, from: Vec2(100, 100), to: Vec2(200, 200))
        drag(model, from: Vec2(300, 100), to: Vec2(400, 200))
        model.perform(.selectAll)
        #expect(group.isEnabled(model))
        group.perform(model)
        #expect(elements(model).count == 1)
        #expect(elements(model)[0].isGroup)
    }
}

@MainActor @Suite struct EditorModelTests {
    @Test func drawingReachesTheDocument() {
        let model = makeModel()
        model.tool = .oval
        drag(model, from: Vec2(100, 100), to: Vec2(200, 200))
        #expect(elements(model).count == 1)
    }

    /// The window's undo manager is what makes the system autosave.
    @Test func changesRegisterWithTheDocumentUndoManager() {
        let model = makeModel()
        let undoManager = UndoManager()
        undoManager.groupsByEvent = false
        model.editor.undoManager = undoManager
        model.tool = .rectangle
        drag(model, from: Vec2(100, 100), to: Vec2(200, 200))
        #expect(undoManager.canUndo)
        undoManager.undo()
        #expect(elements(model).isEmpty)
        undoManager.redo()
        #expect(elements(model).count == 1)
    }

    @Test func toolLettersSwitchTools() {
        let model = makeModel()
        #expect(model.canvas.handle(.character("m")))
        #expect(model.tool == .rectangle)
        #expect(!model.canvas.handle(.character("ß")))
    }

    @Test func pencilSwitchesToEraserAndBack() {
        let model = makeModel()
        model.tool = .freehand
        model.toggleTool()
        #expect(model.tool == .eraser)
        model.toggleTool()
        #expect(model.tool == .freehand)
    }

    @Test func textPicturesAndDrawingsCanBePlaced() throws {
        let model = makeModel()
        #expect(model.place(Data("Hello".utf8)))
        #expect(model.place(Data(#"<svg xmlns="http://www.w3.org/2000/svg" width="10" height="10"><rect width="10" height="10"/></svg>"#.utf8)))
        let png = try ExportFormat.png.data(for: model.document.drawing, scale: 1)
        #expect(model.place(png))
        #expect(elements(model).count == 3)
        #expect(!model.place(Data()))
    }

    /// A real drawing from the old app, arriving the way a paste or drop does.
    @Test func aLargeSVGCanBePlaced() throws {
        let fixture = URL(filePath: #filePath)
            .appending(path: "../../../Fixtures/Goldens/sample_toucan_in_the_shade.svg").standardizedFileURL
        let model = makeModel()
        #expect(model.place(try Data(contentsOf: fixture)))
        #expect(!elements(model).isEmpty)
        #expect(model.editor.canUndo)
    }

    @Test func everyExportFormatProducesData() throws {
        let model = makeModel()
        model.tool = .star
        drag(model, from: Vec2(400, 400), to: Vec2(500, 500))
        for format in ExportFormat.allCases {
            #expect(try !format.data(for: model.document.drawing, scale: 1).isEmpty, "\(format.title)")
        }
    }

    @Test func rulersUseRoundSteps() {
        #expect(Rulers.step(screenPointsPerUnit: 1) == 100)
        #expect(Rulers.step(screenPointsPerUnit: 72) == 1)
        #expect(Rulers.step(screenPointsPerUnit: 0.5) == 200)
    }
}

@MainActor @Suite struct SampleTests {
    @Test func everySampleOpens() throws {
        #expect(SampleDrawings.all.count == 6)
        for url in SampleDrawings.all {
            let drawing = try #require(SampleDrawings.drawing(at: url), "\(url.lastPathComponent)")
            #expect(drawing.layers.contains { !$0.elements.isEmpty })
        }
    }

    @Test func samplesAreInstalledOnceAndNeverOverwrite() throws {
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let suite = "samples-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer {
            try? FileManager.default.removeItem(at: directory)
            defaults.removePersistentDomain(forName: suite)
        }
        let mine = directory.appending(path: SampleDrawings.all[0].lastPathComponent)
        try Data("mine".utf8).write(to: mine)

        SampleDrawings.installOnce(into: directory, defaults: defaults)
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path).count == 6)
        #expect(try Data(contentsOf: mine) == Data("mine".utf8))

        try FileManager.default.removeItem(at: mine)
        SampleDrawings.installOnce(into: directory, defaults: defaults)
        #expect(!FileManager.default.fileExists(atPath: mine.path))
    }
}

@MainActor @Suite struct NewDrawingTests {
    @Test func onlyFreshDrawingsAskForSetupEvenAfterSaving() throws {
        let fresh = LibrePathDocument().drawing
        #expect(fresh.settings.awaitsSetup == true)
        // iPadOS saves a new document and reads it back before showing it.
        let reopened = try DocumentFiles.read(DocumentFiles.write(fresh))
        #expect(reopened.settings.awaitsSetup == true)
        for url in SampleDrawings.all {
            #expect(try #require(SampleDrawings.drawing(at: url)).settings.awaitsSetup == nil)
        }
    }

    @Test func preferencesSetUpNewDrawings() throws {
        let name = "PreferencesTest"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.removePersistentDomain(forName: name)
        #expect(Preferences.newDrawing(defaults).settings.awaitsSetup == true)

        defaults.set(false, forKey: Preferences.asksForPage)
        defaults.set(300.0, forKey: Preferences.pageWidth)
        defaults.set(200.0, forKey: Preferences.pageHeight)
        defaults.set(true, forKey: Preferences.rulers)
        let drawing = Preferences.newDrawing(defaults)
        #expect(drawing.settings.awaitsSetup == nil)
        #expect(drawing.size == Size2(300, 200))
        #expect(drawing.settings.rulersVisible)

        // A size no page can have is passed over.
        defaults.set(0.0, forKey: Preferences.pageWidth)
        #expect(Preferences.newDrawing(defaults).size.width > 0)
    }

    @Test func cancellingKeepsThePageAndStopsAsking() {
        let model = makeModel()
        let size = model.document.drawing.size
        model.editor.setUpPage()
        #expect(model.document.drawing.size == size)
        #expect(model.document.drawing.settings.awaitsSetup == nil)
    }

    @Test func setupSizesThePageAndShowsAllOfIt() {
        let model = makeModel()
        model.setUpPage(size: Size2(2000, 500), units: .centimeters)
        #expect(model.document.drawing.size == Size2(2000, 500))
        #expect(model.document.drawing.settings.units == .centimeters)
        #expect(model.canvas.viewport.scale < 0.5)
        #expect(!model.editor.canUndo)
    }
}
