import SwiftUI

#if os(iOS)
/// The canvas as a SwiftUI view.
public struct CanvasView: UIViewRepresentable {
    private let controller: CanvasController
    private let onPencilAction: (() -> Void)?

    public init(controller: CanvasController, onPencilAction: (() -> Void)? = nil) {
        self.controller = controller
        self.onPencilAction = onPencilAction
    }

    public func makeUIView(context: Context) -> CanvasUIView {
        let view = CanvasUIView(controller: controller)
        view.onPencilAction = onPencilAction
        return view
    }

    public func updateUIView(_ view: CanvasUIView, context: Context) {
        view.onPencilAction = onPencilAction
    }
}
#else
/// The canvas as a SwiftUI view.
public struct CanvasView: NSViewRepresentable {
    private let controller: CanvasController
    private let menuProvider: (() -> NSMenu?)?

    public init(controller: CanvasController, menuProvider: (() -> NSMenu?)? = nil) {
        self.controller = controller
        self.menuProvider = menuProvider
    }

    public func makeNSView(context: Context) -> CanvasNSView {
        let view = CanvasNSView(controller: controller)
        view.menuProvider = menuProvider
        return view
    }

    public func updateNSView(_ view: CanvasNSView, context: Context) {
        view.menuProvider = menuProvider
    }
}
#endif
