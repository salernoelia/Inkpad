#if os(macOS)
import AppKit
import QuickLookThumbnailing
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillFinishLaunching(_ notification: Notification) {
        AppAppearance.apply()
        TextFieldKeys.install()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // With the welcome window off, a launch without a file goes straight to a new drawing.
        guard !WelcomeScene.isWanted else { return }
        DispatchQueue.main.async {
            if NSDocumentController.shared.documents.isEmpty { NSDocumentController.shared.newDocument(nil) }
        }
    }

    /// A click in the Dock with nothing open does what a launch does, not the system's file dialog.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        guard !hasVisibleWindows else { return true }
        if WelcomeScene.isWanted, let window = WelcomeScene.window {
            window.makeKeyAndOrderFront(nil)
        } else if WelcomeScene.isWanted, let open = WelcomeScene.openWindow {
            open(id: WelcomeScene.id)
        } else {
            NSDocumentController.shared.newDocument(nil)
        }
        return false
    }
}

/// Greets with what was open lately, where the system would put up a file dialog.
struct WelcomeScene: Scene {
    static let id = "welcome"
    static let showsAtLaunch = "showsWelcome"

    @AppStorage(Self.showsAtLaunch) private var shows = true

    static var isWanted: Bool { UserDefaults.standard.object(forKey: showsAtLaunch) == nil || UserDefaults.standard.bool(forKey: showsAtLaunch) }

    /// Left by the first drawing, for when the app was started with a file and has no such window yet.
    @MainActor static var openWindow: OpenWindowAction?

    @MainActor static var window: NSWindow? {
        NSApp.windows.first { $0.identifier?.rawValue.hasPrefix(id) == true }
    }

    /// By way of AppKit, as SwiftUI ignores a dismissal while a drawing is still being opened.
    @MainActor static func close() { window?.close() }

    var body: some Scene {
        Window("Welcome to LibrePath", id: Self.id) { WelcomeView() }
            .windowStyle(.hiddenTitleBar)
            .windowResizability(.contentSize)
            .windowBackgroundDragBehavior(.enabled)
            .restorationBehavior(.disabled)
            .defaultPosition(.center)
            .defaultLaunchBehavior(shows ? .presented : .suppressed)
            .commandsRemoved()
    }
}

struct WelcomeButton: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Welcome to LibrePath") { openWindow(id: WelcomeScene.id) }
            .keyboardShortcut("0", modifiers: [.command, .shift])
    }
}

private struct WelcomeView: View {
    private static let recentCount = 5

    @State private var recents: [URL] = []

    var body: some View {
        HStack(spacing: 0) {
            start.frame(width: 260)
            list.frame(width: 330)
        }
        .frame(height: 350)
        // Up under the hidden title bar as well.
        .background(alignment: .trailing) { Rectangle().fill(.fill.quinary).frame(width: 330).ignoresSafeArea() }
        .containerBackground(.windowBackground, for: .window)
        .task {
            // The system reads its list on first being asked, and answers with an empty one until then.
            for wait in [0, 50, 150, 400, 1000] {
                try? await Task.sleep(for: .milliseconds(wait))
                refresh()
                if !recents.isEmpty { return }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in refresh() }
    }

    private var start: some View {
        VStack(spacing: 0) {
            Spacer()
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 96, height: 96)
                .accessibilityHidden(true)
            Text(verbatim: "LibrePath")
                .font(.system(size: 24, weight: .semibold))
                .padding(.top, 8)
            Spacer()
            VStack(spacing: 8) {
                Button { NSDocumentController.shared.newDocument(nil) } label: {
                    Text("New Drawing").frame(maxWidth: .infinity)
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .tooltip(.welcomeNew)
                Button { NSDocumentController.shared.openDocument(nil) } label: {
                    Text("Open…").frame(maxWidth: .infinity)
                }
                .tooltip(.welcomeOpen)
            }
            .controlSize(.extraLarge)
            .buttonBorderShape(.capsule)
        }
        .padding(28)
    }

    @ViewBuilder private var list: some View {
        if recents.isEmpty {
            Text("No Recent Drawings").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(alignment: .leading, spacing: 2) {
                Text("Recent").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                    .padding(.leading, 10)
                    .padding(.bottom, 6)
                ForEach(recents, id: \.self) { url in
                    Button { open(url) } label: { RecentRow(url: url) }
                        .buttonStyle(HoverButtonStyle(cornerRadius: 8))
                        .contextMenu {
                            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                        }
                        .help(Text(verbatim: url.path(percentEncoded: false)))
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
        }
    }

    private func refresh() {
        recents = Array(NSDocumentController.shared.recentDocumentURLs.prefix(Self.recentCount))
    }

    private func open(_ url: URL) {
        NSDocumentController.shared.openDocument(withContentsOf: url, display: true) { document, _, error in
            guard document == nil else { return }
            // Moved or thrown away since.
            if let error { NSApp.presentError(error) }
            recents.removeAll { $0 == url }
        }
    }
}

private struct RecentRow: View {
    let url: URL
    @State private var image: CGImage?
    @Environment(\.displayScale) private var scale

    var body: some View {
        HStack(spacing: 10) {
            Group {
                if let image {
                    Image(decorative: image, scale: scale).resizable().aspectRatio(contentMode: .fit)
                } else {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: url.path(percentEncoded: false)))
                        .resizable().aspectRatio(contentMode: .fit)
                }
            }
            .frame(width: 44, height: 36)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: url.deletingPathExtension().lastPathComponent)
                Text(verbatim: folder).font(.subheadline).foregroundStyle(.secondary)
            }
            .lineLimit(1)
            .truncationMode(.middle)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .frame(height: 48)
        .contentShape(Rectangle())
        .task {
            let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: 44, height: 36), scale: scale,
                                                       representationTypes: .thumbnail)
            image = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).cgImage
        }
    }

    private var folder: String {
        FileManager.default.displayName(atPath: url.deletingLastPathComponent().path(percentEncoded: false))
    }
}

/// While a field is being typed in, the editing keys are about its text. The Edit menu, which acts
/// on objects, would otherwise take them.
@MainActor
enum TextFieldKeys {
    private static var monitor: Any?

    static func install() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            MainActor.assumeIsolated { handles(event) } ? nil : event
        }
    }

    private static func handles(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        guard flags == .command || flags == [.command, .shift],
              let text = event.window?.firstResponder as? NSTextView, text.isFieldEditor else { return false }
        switch (event.charactersIgnoringModifiers?.lowercased(), flags.contains(.shift)) {
        case ("c", false): text.copy(nil)
        case ("x", false): text.cut(nil)
        case ("v", false): text.pasteAsPlainText(nil)
        case ("a", false): text.selectAll(nil)
        case ("z", false): text.undoManager?.undo()
        case ("z", true): text.undoManager?.redo()
        default: return false
        }
        return true
    }
}
#endif
