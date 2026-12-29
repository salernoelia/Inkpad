import CoreGraphics
import Foundation
import ImageIO
import InkCoreGraphics
import InkFormats
import InkGeometry
import InkLegacyImport
import InkModel

/// Reading and writing whole documents: everything the app, the command line
/// tool and the extensions need to get from bytes to a drawing and back.
public enum DocumentFiles {
    public enum Kind: Equatable, Sendable {
        case librePath, legacyInkpad, svg
    }

    public enum FileError: Error, Equatable {
        case unrecognized
    }

    /// Recognizes a file by its contents, so that a wrong extension still opens.
    public static func kind(of data: Data) -> Kind? {
        if Zip.isZip(data) { return .librePath }
        if data.starts(with: Data("bplist00".utf8)) { return .legacyInkpad }
        if Zip.isGzip(data) { return .svg }
        let head = String(decoding: data.prefix(4096), as: UTF8.self)
        if head.contains("<svg") || head.contains("<?xml") { return .svg }
        return nil
    }

    public static func read(_ data: Data, textEngine: any TextLayoutEngine = CoreTextLayoutEngine()) throws -> Drawing {
        switch kind(of: data) {
        case .librePath:
            return try DrawingArchive(entries: Zip.unpack(data)).readDrawing()
        case .legacyInkpad:
            return try LegacyImporter.read(data).drawing
        case .svg:
            let xml = Zip.isGzip(data) ? try Zip.gunzip(data) : data
            return try SVGImporter(textEngine: textEngine).importDrawing(from: xml).drawing
        case nil:
            throw FileError.unrecognized
        }
    }

    /// The `.librepath` package, with a thumbnail for file browsers.
    public static func write(_ drawing: Drawing, exporter: DrawingExporter = DrawingExporter()) throws -> Data {
        // A thumbnail is a convenience; failing to make one must not lose work.
        let thumbnail = try? DrawingExporter.encode(exporter.thumbnail(drawing), type: .png)
        return try Zip.pack(DrawingArchive(drawing: drawing, thumbnail: thumbnail).entries)
    }

    public static func svg(_ drawing: Drawing, compressed: Bool = false,
                           textEngine: any TextLayoutEngine = CoreTextLayoutEngine()) throws -> Data {
        let data = SVGExporter(textEngine: textEngine, areaEngine: CGPathBooleanEngine()).export(drawing)
        return compressed ? try Zip.gzip(data) : data
    }

    /// The stored picture of a document, or a freshly rendered one.
    public static func thumbnail(of data: Data, maxDimension: Double) throws -> CGImage {
        let stored: Data? = switch kind(of: data) {
        case .librePath: try DrawingArchive(entries: Zip.unpack(data)).thumbnail
        default: nil
        }
        // A stored picture is used even when smaller than asked for. File browsers
        // give extensions little memory, and rendering a large drawing to sharpen
        // an icon can get the extension killed, which leaves no icon at all.
        if let stored,
           let source = CGImageSourceCreateWithData(stored as CFData, nil),
           let image = CGImageSourceCreateImageAtIndex(source, 0, nil) {
            return image
        }
        return try DrawingExporter().thumbnail(read(data), maxDimension: min(maxDimension, 1024))
    }
}
