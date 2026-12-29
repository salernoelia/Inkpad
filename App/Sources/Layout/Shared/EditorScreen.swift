import InkEditing
import InkModel
import SwiftUI

/// Hosts the platform layout for one document and presents its sheets.
struct EditorScreen: View {
    let document: LibrePathDocument
    let fileURL: URL?

    @State private var model: EditorModel?
    @Environment(\.undoManager) private var undoManager

    private var name: String {
        fileURL?.deletingPathExtension().lastPathComponent ?? String(localized: "Drawing")
    }

    var body: some View {
        Group {
            if let model {
                content(model)
            } else {
                Color.canvasSurround
            }
        }
        .onAppear {
            if model == nil { model = EditorModel(document: document) }
            adoptUndoManager()
            if document.drawing.settings.awaitsSetup == true { model?.sheet = .newDrawing }
        }
        .onChange(of: undoManager) { adoptUndoManager() }
    }

    /// The document's undo manager is what tells the system to autosave.
    private func adoptUndoManager() {
        guard let model, let undoManager, model.editor.undoManager !== undoManager else { return }
        model.editor.undoManager = undoManager
    }

    @ViewBuilder private func content(_ model: EditorModel) -> some View {
        @Bindable var model = model
        layout(model)
            .focusedSceneValue(\.editorModel, model)
            .overlay(alignment: .bottom) {
                ZStack {
                    if let notice = model.notice { NoticePill(text: notice, symbol: model.noticeSymbol) }
                }
                // Clear of the tool options along the bottom.
                .padding(.bottom, 80)
                .animation(.snappy, value: model.notice)
                .allowsHitTesting(false)
            }
            .sheet(item: $model.sheet) { sheet in
                switch sheet {
                case .documentSettings: DocumentSettingsSheet(model: model)
                case .newDrawing: NewDrawingSheet(model: model)
                case .hueSaturation: ColorAdjustSheet(model: model, mode: .hueSaturation)
                case .colorBalance: ColorAdjustSheet(model: model, mode: .colorBalance)
                case .export: ExportSheet(model: model, name: name)
                }
            }
            .sheet(item: $model.textTarget) { target in
                TextEditSheet(model: model, target: target)
            }
            .alert("Something Went Wrong",
                   isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(verbatim: model.errorMessage ?? "")
            }
    }

    @ViewBuilder private func layout(_ model: EditorModel) -> some View {
        #if os(iOS)
        PadEditorView(model: model, name: name)
        #else
        MacEditorView(model: model, name: name)
        #endif
    }
}

/// A short confirmation, solid and edged like the floating bars.
private struct NoticePill: View {
    let text: String
    let symbol: String

    var body: some View {
        Label(text, systemImage: symbol)
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 18)
            .frame(height: 40)
            .background { Capsule().fill(.background).shadow(color: .black.opacity(0.14), radius: 12, y: 3) }
            .overlay { Capsule().strokeBorder(.separator, lineWidth: 0.5) }
            .transition(.opacity)
    }
}

extension ElementID: @retroactive Identifiable {
    public var id: Self { self }
}
