#if os(iOS)
import SwiftUI
import UIKit

/// The drawing's name, which renames the file.
struct TitleMenu: View {
    let model: EditorModel
    let name: String
    @State private var renaming = false
    @State private var proposed = ""

    var body: some View {
        Menu {
            Button("Rename…", systemImage: "pencil") {
                proposed = name
                renaming = true
            }
        } label: {
            HStack(spacing: 6) {
                Text(verbatim: name).font(.headline).lineLimit(1).truncationMode(.middle)
                Image(systemName: "chevron.down").font(.caption2.weight(.bold)).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 16)
            .frame(height: 44)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .themedGlass()
        .accessibilityLabel(Text(verbatim: name))
        .alert("Rename", isPresented: $renaming) {
            TextField("Name", text: $proposed)
            Button("Cancel", role: .cancel) {}
            Button("Rename") { rename() }
        }
    }

    /// Leaves it to the system's file browser: the file may lie where this app could not move it.
    private func rename() {
        let title = proposed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, title != name, let controller = Self.documentController(),
              let file = controller.document?.fileURL else { return }
        controller.launchOptions.browserViewController.renameDocument(at: file, proposedName: title) { file, error in
            if let file { model.renamed = file.deletingPathExtension().lastPathComponent }
            if let error { model.errorMessage = error.localizedDescription }
        }
    }

    private static func documentController() -> UIDocumentViewController? {
        func search(_ controller: UIViewController) -> UIDocumentViewController? {
            if let found = controller as? UIDocumentViewController { return found }
            return controller.children.lazy.compactMap(search).first
        }
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        return windows.first(where: \.isKeyWindow)?.rootViewController.flatMap(search)
    }
}
#endif
