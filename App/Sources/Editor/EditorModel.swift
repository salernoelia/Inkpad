import InkCanvas
import InkCoreGraphics
import InkEditing
import InkGeometry
import InkModel
import Observation
import SwiftUI

/// The state of one open document window, as SwiftUI sees it.
@MainActor
@Observable
final class EditorModel {
    @ObservationIgnored let document: LibrePathDocument
    @ObservationIgnored let editor: Editor
    let canvas: CanvasController

    /// Bumped separately so that dragging on the canvas does not rebuild panels.
    private var documentRevision = 0
    private var selectionRevision = 0
    private var toolRevision = 0

    var sheet: EditorSheet?
    var errorMessage: String?
    /// The file's new name after renaming it here, which SwiftUI does not report while it is open.
    var renamed: String?
    /// A passing confirmation, such as that an export was saved.
    private(set) var notice: String?
    private(set) var noticeSymbol = "checkmark"
    @ObservationIgnored private var noticeTimeout: Task<Void, Never>?

    @ObservationIgnored private var lastSelection: [Selection] = []
    @ObservationIgnored private var previousTool = ToolKind.select
    @ObservationIgnored private var coalescing: Task<Void, Never>?
    @ObservationIgnored var effectAnimation: Task<Void, Never>?

    init(document: LibrePathDocument) {
        self.document = document
        let textEngine = CachingTextLayoutEngine(CoreTextLayoutEngine())
        editor = Editor(drawing: document.drawing, textEngine: textEngine, booleanEngine: CGPathBooleanEngine())
        canvas = CanvasController(editor: editor)
        editor.options = .stored
        canvas.onChange = { [weak self] in self?.editorDidChange($0) }
        canvas.onTraceEnd = { [weak self] in self?.finishTrace() }
        canvas.onCharacter = { [weak self] in self?.handleCharacter($0) ?? false }
        editor.onRequest = { [weak self] request in
            guard let self else { return }
            switch request {
            case .editText(let id): editor.beginTextEditing(id)
            case .pickedStyle: selectionRevision += 1
            case .explainBlockedLayer:
                let locked = editor.drawing.activeLayer.locked
                confirm(locked ? String(localized: "Layer Is Locked") : String(localized: "Layer Is Hidden"),
                        symbol: locked ? "lock.fill" : "eye.slash")
            case .explainNoArea:
                confirm(String(localized: "No Closed Area"), symbol: "drop")
            case .explainTooComplex:
                confirm(String(localized: "Too Many Shapes at Once"), symbol: "square.on.square.dashed")
            case .tick: tick()
            }
        }
    }

    /// Whether the shapes of a traced image are being made for good.
    private(set) var isFinishingTrace = false
    @ObservationIgnored private lazy var traceRunner = TraceRunner(editor: editor) { [weak self] in
        self?.isFinishingTrace = $0
    }

    func finishTrace() { traceRunner.finish() }

    /// A tick under the finger, where the device can make one.
    private func tick() {
        #if os(macOS)
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .default)
        #else
        ticker.selectionChanged()
        #endif
    }

    #if !os(macOS)
    @ObservationIgnored private lazy var ticker = UISelectionFeedbackGenerator()
    #endif

    /// Shows `message` for a moment.
    func confirm(_ message: String, symbol: String = "checkmark") {
        noticeTimeout?.cancel()
        notice = message
        noticeSymbol = symbol
        AccessibilityNotification.Announcement(message).post()
        noticeTimeout = Task {
            try? await Task.sleep(for: .seconds(1.8))
            if !Task.isCancelled { notice = nil }
        }
    }

    private func editorDidChange(_ change: ChangeSet) {
        if change.documentChanged {
            document.drawing = editor.drawing
            documentRevision += 1
        }
        if editor.effectSession == nil { effectAnimation?.cancel() }
        if change.toolStateChanged {
            toolRevision += 1
            traceRunner.update()
        }
        // What is shown as selected can lag the selection while a finger rests.
        let selection = [editor.selection, editor.displayedSelection]
        if selection != lastSelection {
            lastSelection = selection
            selectionRevision += 1
        }
    }

    /// Reads editor state and re-runs the caller when it changes.
    func observe<T>(_ read: (Editor) -> T) -> T {
        _ = (documentRevision, selectionRevision, toolRevision)
        return read(editor)
    }

    /// The drawing alone, for what a change of selection or tool leaves as it is.
    var observedDrawing: Drawing {
        _ = documentRevision
        return editor.drawing
    }

    var hasSelection: Bool {
        _ = selectionRevision
        return !editor.selection.isEmpty
    }

    // MARK: Tools

    var tool: ToolKind {
        get {
            _ = toolRevision
            return editor.tool
        }
        set {
            guard newValue != editor.tool else { return }
            previousTool = editor.tool
            editor.tool = newValue
            toolRevision += 1
        }
    }

    var options: ToolOptions {
        get {
            _ = toolRevision
            return editor.options
        }
        set {
            editor.options = newValue
            newValue.store()
            toolRevision += 1
        }
    }

    /// Pencil double tap and squeeze switch back and forth.
    func toggleTool() {
        tool = tool == .eraser ? previousTool : .eraser
    }

    private func handleCharacter(_ character: String) -> Bool {
        guard let match = ToolKind.allCases.first(where: { $0.key == character }) else { return false }
        tool = match
        return true
    }

    // MARK: Editing

    func perform(_ command: Command) {
        editor.perform(command)
    }

    var style: InspectedStyle { observe { $0.inspectedStyle } }

    func apply(_ change: StyleChange) {
        editor.apply(change)
        selectionRevision += 1
    }

    /// For controls that report continuous changes with no start and end, such
    /// as the system colour picker: a pause closes the undo step.
    func applyContinuously(_ change: StyleChange) {
        editor.beginInteraction("Change Style")
        apply(change)
        coalescing?.cancel()
        coalescing = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            self?.editor.endInteraction()
        }
    }

    func setInteracting(_ interacting: Bool, name: String) {
        if interacting {
            editor.beginInteraction(name)
        } else {
            editor.endInteraction()
        }
    }

    func duplicatePattern(_ id: PatternID) { editor.duplicatePattern(id) }

    func zoomIn() { canvas.zoom(by: 1.5) }
    func zoomOut() { canvas.zoom(by: 1 / 1.5) }
}

enum EditorSheet: String, Identifiable {
    case documentSettings, newDrawing, hueSaturation, colorBalance, export
    var id: String { rawValue }
}

extension ToolOptions {
    private static let defaultsKey = "toolOptions"

    /// Tool settings carry over between documents.
    static var stored: ToolOptions {
        var options = ToolOptions()
        guard let values = UserDefaults.standard.dictionary(forKey: defaultsKey) as? [String: Double] else { return options }
        options.cornerRadius = values["cornerRadius"] ?? options.cornerRadius
        options.polygonSides = values["polygonSides"].map(Int.init) ?? options.polygonSides
        options.starPoints = values["starPoints"].map(Int.init) ?? options.starPoints
        options.starInnerRatio = values["starInnerRatio"] ?? options.starInnerRatio
        options.spiralDecay = values["spiralDecay"] ?? options.spiralDecay
        options.eraserSize = values["eraserSize"] ?? options.eraserSize
        options.smoothing = values["smoothing"] ?? options.smoothing
        options.widthSource = values["widthSource"].flatMap { StrokeWidthSource(rawValue: Int($0)) } ?? options.widthSource
        options.thinEnd = values["thinEnd"] ?? options.thinEnd
        return options
    }

    func store() {
        UserDefaults.standard.set([
            "cornerRadius": cornerRadius, "polygonSides": Double(polygonSides), "starPoints": Double(starPoints),
            "starInnerRatio": starInnerRatio, "spiralDecay": spiralDecay, "eraserSize": eraserSize,
            "smoothing": smoothing, "widthSource": Double(widthSource.rawValue), "thinEnd": thinEnd,
        ], forKey: Self.defaultsKey)
    }
}

extension EditorModel {
    func setUpPage(size: Size2, units: DocumentUnit) {
        editor.setUpPage(size: size, units: units)
        canvas.zoomToFit()
    }
}
