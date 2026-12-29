import CoreTransferable
import InkCoreGraphics
import InkEditing
import InkFiles
import InkFormats
import InkGeometry
import InkModel
import SwiftUI
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#else
import Photos
import UIKit
#endif

extension UTType {
    static let librePathElements = UTType(exportedAs: "com.salernoelia.librepath.elements")
}

// MARK: - Clipboard

extension EditorModel {
    /// Offers the selection in our own format, as SVG and as a picture.
    func copy() {
        guard let selection = editor.copySelection() else { return }
        let patterns = editor.patterns(usedBy: selection.elements)
        let fragment = ElementFragment(elements: selection.elements, images: selection.images, patterns: patterns)
        var representations: [(UTType, Data)] = []
        if let data = try? fragment.encoded() { representations.append((.librePathElements, data)) }

        let drawing = drawing(containing: selection.elements, images: selection.images, patterns: patterns)
        if let svg = try? DocumentFiles.svg(drawing) { representations.append((.svg, svg)) }
        if let png = try? DrawingExporter().png(drawing, scale: 2) { representations.append((.png, png)) }
        if let text = selection.elements.first?.text, selection.elements.count == 1 {
            representations.append((.utf8PlainText, Data(text.utf8)))
        }
        Pasteboard.write(representations)
    }

    func cut() {
        copy()
        // Cutting takes whole objects, even with some of their points picked.
        editor.select(editor.selection.elements)
        editor.perform(.delete)
    }

    func paste() {
        if let data = Pasteboard.data(for: .librePathElements), let fragment = try? ElementFragment(data: data) {
            editor.paste(fragment.elements, images: fragment.images, patterns: fragment.patterns)
        } else if let data = Pasteboard.data(for: .svg), place(data) {
            return
        } else if let data = Pasteboard.data(for: .png) ?? Pasteboard.data(for: .jpeg) ?? Pasteboard.data(for: .tiff) {
            _ = place(data)
        } else if let text = Pasteboard.string(), !text.isEmpty {
            _ = place(Data(text.utf8))
        }
    }

    /// A drawing holding only these elements, cropped to them.
    private func drawing(containing elements: [Element], images: [ImageID: ImageAsset],
                         patterns: [PatternID: PatternTile]) -> Drawing {
        var drawing = Drawing(size: editor.drawing.size)
        drawing.images = images
        drawing.patterns = patterns
        for element in elements { drawing.append(element) }
        let bounds = DrawingExporter().contentBounds(drawing)
        guard !bounds.isEmpty else { return drawing }
        drawing.layers[0].elements = drawing.layers[0].elements.map {
            $0.transformed(.translation(-bounds.minX, -bounds.minY))
        }
        drawing.size = bounds.size
        return drawing
    }

    // MARK: Bringing things in

    /// Adds a picture, an SVG or a piece of text at `point`, or in the middle
    /// of what is on screen.
    @discardableResult
    func place(_ data: Data, at point: Vec2? = nil) -> Bool {
        let center = point ?? canvas.viewport.visibleDocumentRect.center
        if let asset = ImageAsset(encoded: data) {
            editor.placeImage(asset, at: center)
            return true
        }
        if DocumentFiles.kind(of: data) != nil {
            guard let imported = try? DocumentFiles.read(data) else { return false }
            var elements = imported.layers.flatMap(\.elements)
            guard let bounds = DrawingExporter().image(of: imported) else { return false }
            let offset = center - bounds.center
            elements = elements.map { $0.transformed(.translation(offset.x, offset.y)) }
            editor.paste(elements, images: imported.images, patterns: imported.patterns, name: "Place")
            return true
        }
        if let text = String(data: data, encoding: .utf8), !text.isEmpty {
            let width = min(400, editor.drawing.size.width)
            let element = Element(content: .text(TextBox(
                text: text, fontName: editor.defaults.fontName, fontSize: editor.defaults.fontSize,
                alignment: editor.defaults.alignment, width: width,
                transform: .translation(center.x - width / 2, center.y)), Style(fill: editor.defaults.fill ?? .color(.black))))
            editor.paste([element], name: "Paste Text")
            return true
        }
        return false
    }

    func place(contentsOf url: URL, at point: Vec2? = nil) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer {
            if scoped { url.stopAccessingSecurityScopedResource() }
        }
        guard let data = try? Data(contentsOf: url), place(data, at: point) else {
            errorMessage = String(localized: "“\(url.lastPathComponent)” could not be imported.")
            return
        }
    }
}

extension DrawingExporter {
    /// The area a drawing's contents cover, or nothing for an empty drawing.
    fileprivate func image(of drawing: Drawing) -> Rect? {
        let bounds = contentBounds(drawing)
        return bounds.isEmpty ? nil : bounds
    }
}

@MainActor
enum Pasteboard {
    static func write(_ representations: [(UTType, Data)]) {
        #if os(macOS)
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        for (type, data) in representations {
            pasteboard.setData(data, forType: NSPasteboard.PasteboardType(type.identifier))
        }
        #else
        UIPasteboard.general.items = [Dictionary(uniqueKeysWithValues: representations.map { ($0.0.identifier, $0.1 as Any) })]
        #endif
    }

    static func data(for type: UTType) -> Data? {
        #if os(macOS)
        NSPasteboard.general.data(forType: NSPasteboard.PasteboardType(type.identifier))
        #else
        UIPasteboard.general.data(forPasteboardType: type.identifier)
        #endif
    }

    static func string() -> String? {
        #if os(macOS)
        NSPasteboard.general.string(forType: .string)
        #else
        UIPasteboard.general.string
        #endif
    }
}

// MARK: - Export

enum ExportFormat: String, CaseIterable, Identifiable {
    case png, jpeg, pdf, svg, svgz

    var id: String { rawValue }

    var type: UTType {
        switch self {
        case .png: .png
        case .jpeg: .jpeg
        case .pdf: .pdf
        case .svg: .svg
        case .svgz: .compressedSVG
        }
    }

    var title: String {
        switch self {
        case .png: "PNG"
        case .jpeg: "JPEG"
        case .pdf: "PDF"
        case .svg: "SVG"
        case .svgz: "SVGZ"
        }
    }

    var isRaster: Bool { self == .png || self == .jpeg }

    func data(for drawing: Drawing, scale: Double) throws -> Data {
        let exporter = DrawingExporter()
        return switch self {
        case .png: try exporter.png(drawing, scale: scale, trim: false)
        case .jpeg: try exporter.jpeg(drawing, scale: scale, trim: false)
        case .pdf: try exporter.pdf(drawing)
        case .svg: try DocumentFiles.svg(drawing)
        case .svgz: try DocumentFiles.svg(drawing, compressed: true)
        }
    }
}

/// An export that is only produced when a destination asks for it.
struct ExportedDrawing: Transferable {
    let drawing: Drawing
    let format: ExportFormat
    let scale: Double
    let name: String

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .png) { try $0.format.data(for: $0.drawing, scale: $0.scale) }
            .exportingCondition { $0.format == .png }
            .suggestedFileName { "\($0.name).png" }
        DataRepresentation(exportedContentType: .jpeg) { try $0.format.data(for: $0.drawing, scale: $0.scale) }
            .exportingCondition { $0.format == .jpeg }
            .suggestedFileName { "\($0.name).jpg" }
        DataRepresentation(exportedContentType: .pdf) { try $0.format.data(for: $0.drawing, scale: $0.scale) }
            .exportingCondition { $0.format == .pdf }
            .suggestedFileName { "\($0.name).pdf" }
        DataRepresentation(exportedContentType: .svg) { try $0.format.data(for: $0.drawing, scale: $0.scale) }
            .exportingCondition { $0.format == .svg }
            .suggestedFileName { "\($0.name).svg" }
        DataRepresentation(exportedContentType: .compressedSVG) { try $0.format.data(for: $0.drawing, scale: $0.scale) }
            .exportingCondition { $0.format == .svgz }
            .suggestedFileName { "\($0.name).svgz" }
    }
}

struct DataFile: FileDocument {
    static let readableContentTypes: [UTType] = [.data]
    /// Naming every format keeps the file's extension when it is saved.
    static let writableContentTypes: [UTType] = ExportFormat.allCases.map(\.type)
    let data: Data

    init(data: Data) { self.data = data }

    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

// MARK: - Printing and Photos

extension EditorModel {
    func printDrawing(_ part: Drawing? = nil) {
        let drawing = part ?? editor.drawing.finished
        guard let pdf = try? DrawingExporter().pdf(drawing) else { return }
        #if os(macOS)
        guard let image = NSImage(data: pdf) else { return }
        let size = NSSize(width: drawing.size.width, height: drawing.size.height)
        let view = NSImageView(frame: NSRect(origin: .zero, size: size))
        view.image = image
        let info = NSPrintInfo.shared.copy() as! NSPrintInfo
        info.horizontalPagination = .fit
        info.verticalPagination = .fit
        info.orientation = size.width > size.height ? .landscape : .portrait
        NSPrintOperation(view: view, printInfo: info).run()
        #else
        let controller = UIPrintInteractionController.shared
        controller.printingItem = pdf
        controller.present(animated: true)
        #endif
    }

    #if os(iOS)
    func saveToPhotos(_ drawing: Drawing) {
        guard let png = try? DrawingExporter().png(drawing, scale: 2, background: .white, trim: false) else { return }
        Task {
            do {
                try await PHPhotoLibrary.shared().performChanges {
                    PHAssetCreationRequest.forAsset().addResource(with: .photo, data: png, options: nil)
                }
                confirm(String(localized: "Saved to Photos"))
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
    #endif
}
