import Foundation
import InkFiles
import InkModel

/// The drawings that ship with the app.
enum SampleDrawings {
    static var all: [URL] {
        (Bundle.main.urls(forResourcesWithExtension: "inkpad", subdirectory: nil) ?? [])
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    static func name(of url: URL) -> String {
        url.deletingPathExtension().lastPathComponent
    }

    static func drawing(at url: URL) -> Drawing? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? DocumentFiles.read(data)
    }

    /// Puts the samples next to the user's own drawings on first launch, so
    /// that the document browser is not empty. Deleted samples stay deleted.
    static func installOnce(into directory: URL = .documentsDirectory, defaults: UserDefaults = .standard) {
        let key = "installedSamples"
        guard !defaults.bool(forKey: key) else { return }
        defaults.set(true, forKey: key)
        for url in all {
            // Never replaces a drawing that happens to have the same name.
            try? FileManager.default.copyItem(at: url, to: directory.appending(path: url.lastPathComponent))
        }
    }
}
