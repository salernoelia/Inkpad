import InkCanvas
import InkEditing
import InkGeometry
import SwiftUI
import UniformTypeIdentifiers

/// The canvas with its rulers and drop target, shared by both layouts.
struct CanvasArea: View {
    let model: EditorModel

    var body: some View {
        let settings = model.observe { $0.drawing.settings }
        ZStack {
            Color.canvasSurround
            #if os(iOS)
            CanvasView(controller: model.canvas, onPencilAction: { model.toggleTool() })
            #else
            CanvasView(controller: model.canvas, menuProvider: { ContextMenu.menu(for: model) })
            #endif
            if settings.rulersVisible {
                Rulers(canvas: model.canvas, unit: settings.units)
            }
        }
        .onDrop(of: [.image, .svg, .fileURL, .plainText], isTargeted: nil) { providers, location in
            drop(providers, at: model.canvas.viewport.toDocument(Vec2(location.x, location.y)))
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Drawing canvas")
    }

    private func drop(_ providers: [NSItemProvider], at point: Vec2) -> Bool {
        var accepted = false
        for provider in providers {
            let types: [UTType] = [.svg, .png, .jpeg, .heic, .tiff, .gif, .utf8PlainText]
            if let type = types.first(where: { provider.hasItemConformingToTypeIdentifier($0.identifier) }) {
                accepted = true
                _ = provider.loadDataRepresentation(for: type) { data, _ in
                    guard let data else { return }
                    Task { @MainActor in model.place(data, at: point) }
                }
            } else if provider.canLoadObject(ofClass: URL.self) {
                accepted = true
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    guard let url else { return }
                    Task { @MainActor in model.place(contentsOf: url, at: point) }
                }
            }
        }
        return accepted
    }
}

extension Color {
    /// The area around the page.
    static var canvasSurround: Color {
        #if os(iOS)
        Color(uiColor: .systemGray5)
        #else
        Color(nsColor: .underPageBackgroundColor)
        #endif
    }
}
