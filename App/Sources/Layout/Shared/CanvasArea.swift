import InkCanvas
import InkEditing
import InkGeometry
import SwiftUI
import UniformTypeIdentifiers

/// The canvas with its rulers and drop target, shared by both layouts.
struct CanvasArea: View {
    let model: EditorModel
    /// Where what is clear of the toolbar begins, in the canvas.
    @State private var origin = Vec2.zero

    private nonisolated static let space = "canvasArea"

    var body: some View {
        let settings = model.observe { $0.drawing.settings }
        let rulers = model.showsRulers
        ZStack {
            canvas
                .onGeometryChange(for: CGPoint.self) { $0.frame(in: .named(Self.space)).origin } action: {
                    origin = Vec2(-$0.x, -$0.y)
                }
                // On touch it runs on under the toolbar and to the edges.
                #if os(iOS)
                .ignoresSafeArea()
                #endif
            if rulers {
                Rulers(canvas: model.canvas, unit: settings.units, guides: model.observe { $0.rulerGuides },
                       origin: origin)
                    #if os(iOS)
                    .ignoresSafeArea(.container, edges: [.bottom, .trailing])
                    #endif
            }
        }
        .coordinateSpace(.named(Self.space))
        .overlay(alignment: .topTrailing) {
            // Going out of a group comes before going out of the tile it is in.
            Group {
                if model.isFocused { FocusPill(model: model) } else { TilePill(model: model) }
            }
                .padding(.top, 8 + (rulers ? Rulers.thickness : 0))
                .padding(.trailing, 12)
        }
        .onChange(of: origin + (rulers ? Vec2(Rulers.thickness, Rulers.thickness) : .zero), initial: true) {
            model.canvas.rulerInset = $1
        }
    }

    private var canvas: some View {
        ZStack {
            Color.canvasSurround
            #if os(iOS)
            CanvasView(controller: model.canvas, onPencilAction: { model.toggleTool() })
            #else
            CanvasView(controller: model.canvas, menuProvider: { ContextMenu.menu(for: model) })
            #endif
        }
        .overlay(alignment: .topLeading) { EffectGrips(model: model) }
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
struct StraightenButton: View {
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
                .contentShape(Capsule())
                .glassEffect(.regular.interactive())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Straighten canvas")
        }
    }
}
#endif

extension EditorModel {
    /// Whether the parts of a group are being worked on.
    var isFocused: Bool { observe { $0.focus != nil } }

    /// Straight rulers cannot measure a turned page.
    var showsRulers: Bool {
        observe { $0.drawing.settings.rulersVisible } && canvas.viewport.rotation == 0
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
