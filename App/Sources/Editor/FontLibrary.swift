import CoreText
import Foundation

/// Fonts the user brought in, kept in the app's support folder.
enum FontLibrary {
    private static var directory: URL {
        URL.applicationSupportDirectory.appending(path: "Fonts", directoryHint: .isDirectory)
    }

    /// Makes previously imported fonts available again.
    static func registerAll() {
        let urls = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        for url in urls {
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
    }

    /// Copies and registers a font file. Returns a message if that failed.
    static func install(_ source: URL) -> String? {
        let scoped = source.startAccessingSecurityScopedResource()
        defer {
            if scoped { source.stopAccessingSecurityScopedResource() }
        }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let target = directory.appending(path: source.lastPathComponent)
            if !FileManager.default.fileExists(atPath: target.path) {
                try FileManager.default.copyItem(at: source, to: target)
            }
            var error: Unmanaged<CFError>?
            if !CTFontManagerRegisterFontsForURL(target as CFURL, .process, &error) {
                let failure = error?.takeRetainedValue()
                // Registering twice is not a problem worth reporting.
                if let failure, CFErrorGetCode(failure) != CTFontManagerError.alreadyRegistered.rawValue {
                    try? FileManager.default.removeItem(at: target)
                    return CFErrorCopyDescription(failure) as String
                }
            }
            return nil
        } catch {
            return error.localizedDescription
        }
    }
}
