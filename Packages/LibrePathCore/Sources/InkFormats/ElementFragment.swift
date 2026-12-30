import Foundation
import InkGeometry
import InkModel

/// Elements together with the images they need, as put on the clipboard.
public struct ElementFragment: Hashable, Sendable {
    public var elements: [Element]
    public var images: [ImageID: ImageAsset]
    public var patterns: [PatternID: PatternTile]

    public init(elements: [Element], images: [ImageID: ImageAsset] = [:], patterns: [PatternID: PatternTile] = [:]) {
        self.elements = elements
        self.images = images
        self.patterns = patterns
    }

    /// Collects the images and tiles that `elements` refer to from `drawing`.
    public init(elements: [Element], from drawing: Drawing) {
        var images: [ImageID: ImageAsset] = [:]
        var patterns: [PatternID: PatternTile] = [:]
        var pending = elements
        while let element = pending.popLast() {
            element.forEachDescendant {
                if case .image(let id, _) = $0.content { images[id] = drawing.images[id] }
                for id in $0.style?.patternIDs ?? [] where patterns[id] == nil {
                    guard let tile = drawing.patterns[id] else { continue }
                    patterns[id] = tile
                    pending += tile.elements
                }
            }
        }
        self.init(elements: elements, images: images, patterns: patterns)
    }

    private struct Image: Codable {
        var id: ImageID
        var width: Double
        var height: Double
        var mimeType: String
        var data: Data
    }

    private struct Payload: Codable {
        var formatVersion: Int
        var elements: [ElementRecord]
        var images: [Image]
        var patterns: [PatternRecord]?
    }

    public func encoded() throws -> Data {
        try encoded(fast: true)
    }

    func encoded(fast: Bool) throws -> Data {
        do {
            let payload = Payload(
                formatVersion: DrawingArchive.formatVersion,
                elements: try ElementRecords.flatten(elements),
                images: images.sorted { $0.key.sha256 < $1.key.sha256 }.map {
                    Image(id: $0.key, width: $0.value.pixelSize.width, height: $0.value.pixelSize.height,
                          mimeType: $0.value.mimeType, data: $0.value.data)
                },
                patterns: patterns.isEmpty ? nil : try ElementRecords.flatten(patterns))
            return fast ? try NodeArrays.encode(payload) : try ArchiveJSON.encoder().encode(payload)
        } catch let error as ElementRecords.Malformed {
            throw DrawingArchiveError.encodingFailed(error.reason)
        } catch {
            throw DrawingArchiveError.encodingFailed(String(describing: error))
        }
    }

    /// Element identifiers are those of the source; `Drawing.append` assigns new ones.
    public init(data: Data) throws {
        try self.init(data: data, fast: true)
    }

    init(data: Data, fast: Bool) throws {
        struct Version: Codable { var formatVersion: Int }
        let payload: Payload
        if fast, let read = NodeArrays.decode(Payload.self, from: data), read.formatVersion == DrawingArchive.formatVersion {
            payload = read
        } else {
            guard !ArchiveJSON.isTooDeep(data) else { throw DrawingArchiveError.invalidDrawing("too deeply nested") }
            let decoder = ArchiveJSON.decoder()
            do {
                let version = try decoder.decode(Version.self, from: data).formatVersion
                guard version == DrawingArchive.formatVersion else {
                    throw DrawingArchiveError.unsupportedVersion(version)
                }
                payload = try decoder.decode(Payload.self, from: data)
            } catch let error as DrawingArchiveError {
                throw error
            } catch {
                throw DrawingArchiveError.invalidDrawing(String(describing: error))
            }
        }
        var images: [ImageID: ImageAsset] = [:]
        for image in payload.images {
            guard ImageID(hashing: image.data) == image.id else {
                throw DrawingArchiveError.corruptImage(image.id.sha256)
            }
            images[image.id] = ImageAsset(data: image.data,
                                          pixelSize: Size2(ModelSanitizer.size(image.width), ModelSanitizer.size(image.height)),
                                          mimeType: image.mimeType)
        }
        do {
            self.init(elements: try ElementRecords.build(payload.elements), images: images,
                      patterns: try ElementRecords.build(payload.patterns ?? []))
        } catch let error as ElementRecords.Malformed {
            throw DrawingArchiveError.invalidDrawing(error.reason)
        }
    }
}
