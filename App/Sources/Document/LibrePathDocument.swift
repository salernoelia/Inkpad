import InkFiles
import InkGeometry
import InkModel
import SwiftUI
import Synchronization
import UniformTypeIdentifiers

extension UTType {
    static let librePathDocument = UTType(exportedAs: "com.salernoelia.librepath.document")
    static let legacyInkpad = UTType(importedAs: "com.taptrix.inkpad")
    static let compressedSVG = UTType(importedAs: "com.salernoelia.librepath.svgz")
}

/// A drawing on disk. Everything is read into the model; saving always writes
/// the current format.
final class LibrePathDocument: ReferenceFileDocument {
    typealias Snapshot = Drawing

    static let readableContentTypes: [UTType] = [.librePathDocument, .legacyInkpad, .svg, .compressedSVG]
    static let writableContentTypes: [UTType] = [.librePathDocument]

    /// SwiftUI reads and writes documents off the main thread.
    private let storage: Mutex<Drawing>

    var drawing: Drawing {
        get { storage.withLock { $0 } }
        set { storage.withLock { $0 = newValue } }
    }

    init() {
        var drawing = Drawing(size: Size2(1024, 768))
        drawing.settings.units = Locale.current.measurementSystem == .metric ? .millimeters : .points
        drawing.settings.awaitsSetup = true
        storage = Mutex(drawing)
    }

    init(drawing: Drawing) {
        storage = Mutex(drawing)
    }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        storage = Mutex(try DocumentFiles.read(data))
    }

    func snapshot(contentType: UTType) throws -> Drawing { drawing }

    func fileWrapper(snapshot: Drawing, configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: try DocumentFiles.write(snapshot))
    }
}
