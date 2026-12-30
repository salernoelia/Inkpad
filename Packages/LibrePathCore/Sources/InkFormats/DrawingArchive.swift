import Foundation
import InkGeometry
import InkModel

public enum DrawingArchiveError: Error, Equatable, Sendable {
    case missingEntry(String)
    /// The manifest names a major format version this build cannot read.
    case unsupportedVersion(Int)
    case invalidManifest(String)
    case invalidDrawing(String)
    /// An image entry does not match its content hash.
    case corruptImage(String)
    case encodingFailed(String)
}

/// The version 2 document format as a set of named entries. Packing the entries
/// into a ZIP file is left to the platform.
public struct DrawingArchive: Hashable, Sendable {
    public static let formatVersion = 2
    public static let applicationName = "LibrePath"

    public static let manifestEntry = "manifest.json"
    public static let drawingEntry = "drawing.json"
    public static let thumbnailEntry = "thumbnail.png"
    public static let imagePrefix = "images/"

    public var entries: [String: Data]

    public init(entries: [String: Data]) {
        self.entries = entries
    }

    public var thumbnail: Data? { entries[Self.thumbnailEntry] }

    private struct Manifest: Codable {
        var formatVersion: Int
        /// Informative only, so another writer may leave it out.
        var application: String?
    }

    private struct ImageRecord: Codable {
        var id: ImageID
        var width: Double
        var height: Double
        var mimeType: String
    }

    private struct LayerRecord: Codable {
        var id: LayerID
        var name: String
        var visible: Bool
        var locked: Bool
        var opacity: Double
        /// Left out when normal, so older files and readers are unaffected.
        var blendMode: InkBlendMode?
        var highlightColor: InkColor
        var elements: [ElementRecord]
    }

    private struct Document: Codable {
        var size: Size2
        var settings: DrawingSettings
        var layers: [LayerRecord]
        var activeLayer: LayerID
        var lastID: UInt64
        var images: [ImageRecord]
        /// Left out when there are none.
        var patterns: [PatternRecord]?
    }

    // MARK: Writing

    /// Only images that some element refers to are written.
    public init(drawing: Drawing, thumbnail: Data? = nil) throws {
        try self.init(drawing: drawing, thumbnail: thumbnail, fast: true)
    }

    /// Without `fast` everything goes through JSONEncoder, which the tests
    /// compare the two against.
    init(drawing: Drawing, thumbnail: Data?, fast: Bool) throws {
        var entries: [String: Data] = [:]
        do {
            var referenced: Set<ImageID> = []
            let layers = try drawing.layers.filter { $0.editsPattern == nil }.map { layer in
                let records = try ElementRecords.flatten(layer.elements)
                referenced.formUnion(records.compactMap(\.image))
                return LayerRecord(id: layer.id, name: layer.name, visible: layer.visible, locked: layer.locked,
                                   opacity: layer.opacity,
                                   blendMode: layer.blendMode == .normal ? nil : layer.blendMode,
                                   highlightColor: layer.highlightColor, elements: records)
            }
            let patterns = try ElementRecords.flatten(drawing.patterns)
            referenced.formUnion(patterns.flatMap(\.elements).compactMap(\.image))
            var images: [ImageRecord] = []
            for id in referenced.sorted(by: { $0.sha256 < $1.sha256 }) {
                guard let asset = drawing.images[id] else { continue }
                images.append(ImageRecord(id: id, width: asset.pixelSize.width, height: asset.pixelSize.height,
                                          mimeType: asset.mimeType))
                entries[Self.imagePrefix + id.sha256] = asset.data
            }
            let document = Document(size: drawing.size, settings: drawing.settings, layers: layers,
                                    activeLayer: drawing.finished.activeLayerID, lastID: drawing.lastID, images: images,
                                    patterns: patterns.isEmpty ? nil : patterns)
            let encoder = ArchiveJSON.encoder()
            entries[Self.manifestEntry] = try encoder.encode(
                Manifest(formatVersion: Self.formatVersion, application: Self.applicationName))
            entries[Self.drawingEntry] = fast ? try NodeArrays.encode(document) : try encoder.encode(document)
        } catch let error as ElementRecords.Malformed {
            throw DrawingArchiveError.encodingFailed(error.reason)
        } catch {
            throw DrawingArchiveError.encodingFailed(String(describing: error))
        }
        if let thumbnail { entries[Self.thumbnailEntry] = thumbnail }
        self.entries = entries
    }

    // MARK: Reading

    /// Entries the format does not know about are ignored.
    public func readDrawing() throws -> Drawing {
        try readDrawing(fast: true)
    }

    /// Without `fast` everything goes through JSONDecoder.
    func readDrawing(fast: Bool) throws -> Drawing {
        let decoder = ArchiveJSON.decoder()

        guard let manifestData = entries[Self.manifestEntry] else {
            throw DrawingArchiveError.missingEntry(Self.manifestEntry)
        }
        let manifest: Manifest
        do {
            guard !ArchiveJSON.isTooDeep(manifestData) else { throw DrawingArchiveError.invalidManifest("too deeply nested") }
            manifest = try decoder.decode(Manifest.self, from: manifestData)
        } catch let error as DrawingArchiveError {
            throw error
        } catch {
            throw DrawingArchiveError.invalidManifest(String(describing: error))
        }
        guard manifest.formatVersion == Self.formatVersion else {
            throw DrawingArchiveError.unsupportedVersion(manifest.formatVersion)
        }

        guard let drawingData = entries[Self.drawingEntry] else {
            throw DrawingArchiveError.missingEntry(Self.drawingEntry)
        }
        let document: Document
        if fast, let read = NodeArrays.decode(Document.self, from: drawingData) {
            document = read
        } else {
            guard !ArchiveJSON.isTooDeep(drawingData) else {
                throw DrawingArchiveError.invalidDrawing("too deeply nested")
            }
            do {
                document = try decoder.decode(Document.self, from: drawingData)
            } catch {
                throw DrawingArchiveError.invalidDrawing(String(describing: error))
            }
        }

        var images: [ImageID: ImageAsset] = [:]
        for record in document.images {
            let name = Self.imagePrefix + record.id.sha256
            guard let data = entries[name] else { throw DrawingArchiveError.missingEntry(name) }
            guard ImageID(hashing: data) == record.id else { throw DrawingArchiveError.corruptImage(name) }
            images[record.id] = ImageAsset(data: data, pixelSize: Size2(ModelSanitizer.size(record.width),
                                                                       ModelSanitizer.size(record.height)),
                                           mimeType: record.mimeType)
        }

        guard document.size.width.isFinite, document.size.height.isFinite,
              document.size.width > 0, document.size.height > 0 else {
            throw DrawingArchiveError.invalidDrawing("invalid page size")
        }
        var settings = document.settings
        settings.gridSpacing = ModelSanitizer.size(settings.gridSpacing)
        settings.guides = ModelSanitizer.guides(settings.guides)

        let layers: [InkLayer]
        let patterns: [PatternID: PatternTile]
        do {
            patterns = try ElementRecords.build(document.patterns ?? [])
            layers = try document.layers.map {
                InkLayer(id: $0.id, name: $0.name, visible: $0.visible, locked: $0.locked,
                         opacity: min(1, max(0, ModelSanitizer.number($0.opacity, fallback: 1))),
                         blendMode: $0.blendMode ?? .normal,
                         highlightColor: ModelSanitizer.color($0.highlightColor),
                         elements: try ElementRecords.build($0.elements))
            }
        } catch let error as ElementRecords.Malformed {
            throw DrawingArchiveError.invalidDrawing(error.reason)
        }

        var drawing = Self.rebuild(size: document.size, settings: settings, layers: layers,
                                   activeLayer: document.activeLayer, lastID: document.lastID, images: images)
        drawing.patterns = patterns
        return drawing
    }

    /// Identifiers above this are renumbered rather than restored, because
    /// restoring means counting up to them.
    private static let restorableIDLimit: UInt64 = 20_000_000

    /// `Drawing` has no initializer that accepts existing identifiers, but its
    /// layers are settable and its counter can be advanced.
    private static func rebuild(size: Size2, settings: DrawingSettings, layers: [InkLayer], activeLayer: LayerID,
                                lastID: UInt64, images: [ImageID: ImageAsset]) -> Drawing {
        var layerIDs: Set<LayerID> = []
        var elementIDs: Set<ElementID> = []
        var highest: UInt64 = 0
        var unique = true
        for layer in layers {
            unique = layerIDs.insert(layer.id).inserted && unique
            highest = max(highest, layer.id.raw)
            for element in layer.elements {
                element.forEachDescendant {
                    unique = elementIDs.insert($0.id).inserted && unique
                    highest = max(highest, $0.id.raw)
                }
            }
        }

        let target = max(lastID, highest)
        guard unique, !layers.isEmpty, highest <= restorableIDLimit else {
            let index = layers.firstIndex { $0.id == activeLayer } ?? layers.count - 1
            return Drawing(size: size, settings: settings, layers: layers, activeLayerIndex: index, images: images)
        }

        var drawing = Drawing(size: size, settings: settings)
        drawing.layers = layers
        drawing.activeLayerID = layerIDs.contains(activeLayer) ? activeLayer : layers[layers.count - 1].id
        drawing.images = images
        while drawing.lastID < min(target, restorableIDLimit) { _ = drawing.makeElementID() }
        return drawing
    }
}
