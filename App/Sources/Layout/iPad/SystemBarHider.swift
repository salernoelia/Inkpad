#if os(iOS)
import SwiftUI
import UIKit

/// Hides the document's own navigation bar, which belongs to a controller around the editor that
/// SwiftUI's `toolbarVisibility` does not reach.
struct SystemBarHider: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> Controller { Controller() }
    func updateUIViewController(_ controller: Controller, context: Context) {}

    final class Controller: UIViewController {
        private weak var hidden: UINavigationController?

        override func viewIsAppearing(_ animated: Bool) {
            super.viewIsAppearing(animated)
            hide()
        }

        override func viewWillLayoutSubviews() {
            super.viewWillLayoutSubviews()
            hide()
        }

        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            hidden?.setNavigationBarHidden(false, animated: false)
            hidden = nil
        }

        private func hide() {
            // The outermost, as the editor may be in others of SwiftUI's own.
            var next = parent
            while let controller = next {
                if let navigation = controller as? UINavigationController {
                    if !navigation.isNavigationBarHidden { navigation.setNavigationBarHidden(true, animated: false) }
                    hidden = navigation
                }
                next = controller.parent
            }
        }
    }
}
#endif
