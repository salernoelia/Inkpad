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
            // Straight rulers cannot measure a turned page.
            if settings.rulersVisible, model.canvas.viewport.rotation == 0 {
                Rulers(canvas: model.canvas, unit: settings.units)
            }
        }
        #if os(iOS)
        .overlay(alignment: .bottomTrailing) { StraightenButton(canvas: model.canvas) }
        #endif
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

#if os(iOS)
/// How far the canvas is turned, there while it is; a tap puts it upright.
private struct StraightenButton: View {
    let canvas: CanvasController

    var body: some View {
        let degrees = Int((canvas.viewport.rotation * 180 / .pi).rounded())
        if canvas.viewport.rotation != 0 {
            Button {
                canvas.rotate(to: 0)
            } label: {
                Label {
                    Text(verbatim: "\(degrees)°").monospacedDigit()
                } icon: {
                    Image(systemName: "arrow.counterclockwise")
                }
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 16)
                .frame(height: 40)
                .background { Capsule().fill(.background).shadow(color: .black.opacity(0.14), radius: 12, y: 3) }
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .padding(20)
            .accessibilityLabel("Straighten canvas")
        }
    }
}
#endif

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
