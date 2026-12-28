import Foundation
import ImageIO
import InkGeometry
import InkModel
import UniformTypeIdentifiers

public enum LegacyImportError: Error, Equatable {
    case notAnInkpadArchive
    case corrupt(String)
}

public struct LegacyDocument: Sendable {
    public var drawing: Drawing
    /// JPEG preview stored in the file.
    public var thumbnail: Data?
}

/// Reads documents written by the Objective-C app. Import only.
public enum LegacyImporter {
    public static func read(_ data: Data) throws -> LegacyDocument {
        let unarchiver: NSKeyedUnarchiver
        do {
            unarchiver = try NSKeyedUnarchiver(forReadingFrom: data)
        } catch {
            throw LegacyImportError.notAnInkpadArchive
        }
        unarchiver.requiresSecureCoding = false
        unarchiver.decodingFailurePolicy = .setErrorAndReturn
        for (name, type) in classMap {
            unarchiver.setClass(type as AnyClass, forClassName: name)
        }
        defer { unarchiver.finishDecoding() }

        guard unarchiver.containsValue(forKey: "WDDrawingKey") else { throw LegacyImportError.notAnInkpadArchive }
        guard let legacy = unarchiver.decodeObject(forKey: "WDDrawingKey") as? LegacyDrawing else {
            throw LegacyImportError.corrupt(unarchiver.error.map { String(describing: $0) } ?? "drawing could not be decoded")
        }
        if let error = unarchiver.error { throw LegacyImportError.corrupt(String(describing: error)) }
        let thumbnail = unarchiver.decodeObject(forKey: "WDThumbnailKey") as? Data

        var converter = Converter()
        return LegacyDocument(drawing: converter.drawing(legacy), thumbnail: thumbnail)
    }

    private static var classMap: [String: LegacyObject.Type] { [
        "WDDrawing": LegacyDrawing.self,
        "WDLayer": LegacyLayer.self,
        "WDElement": LegacyElement.self,
        "WDStylable": LegacyStylable.self,
        "WDAbstractPath": LegacyAbstractPath.self,
        "WDPath": LegacyPath.self,
        "WDCompoundPath": LegacyCompoundPath.self,
        "WDTextPath": LegacyTextPath.self,
        "WDText": LegacyText.self,
        "WDImage": LegacyImage.self,
        "WDImageData": LegacyImageData.self,
        "WDGroup": LegacyGroup.self,
        "WDBezierNode": LegacyBezierNode.self,
        "WDColor": LegacyColor.self,
        "WDGradient": LegacyGradient.self,
        "WDGradientStop": LegacyGradientStop.self,
        "WDFillTransform": LegacyFillTransform.self,
        "WDShadow": LegacyShadow.self,
        "WDStrokeStyle": LegacyStrokeStyle.self,
        "UIColor": LegacyUIColor.self,
        "UIDeviceRGBColor": LegacyUIColor.self,
        "UIDeviceWhiteColor": LegacyUIColor.self,
        "UICachedDeviceRGBColor": LegacyUIColor.self,
        "UIPlaceholderColor": LegacyUIColor.self,
    ] }
}

private struct Converter {
    var images: [ImageID: ImageAsset] = [:]

    mutating func drawing(_ legacy: LegacyDrawing) -> Drawing {
        let dims = legacy.dimensions
        let size = Size2(dims.count == 2 ? max(1, dims[0]) : 612, dims.count == 2 ? max(1, dims[1]) : 792)
        var layers: [InkLayer] = []
        var activeIndex = legacy.layers.count - 1
        for (index, layer) in legacy.layers.enumerated() {
            if layer === legacy.activeLayer { activeIndex = index }
            let highlight = layer.highlight.map { InkColor(red: $0.red, green: $0.green, blue: $0.blue, alpha: $0.alpha) }
                ?? Drawing.highlightColor(at: index)
            var converted = InkLayer(id: LayerID(0), name: layer.name, visible: layer.visible, locked: layer.locked,
                                     opacity: min(1, max(0, layer.opacity)), highlightColor: highlight)
            converted.elements = layer.elements.compactMap { element($0) }
            layers.append(converted)
        }
        let settings = settings(legacy.settings)
        return Drawing(size: size, settings: settings, layers: layers, activeLayerIndex: activeIndex, images: images)
    }

    func settings(_ raw: [String: Any]) -> DrawingSettings {
        func flag(_ key: String) -> Bool { (raw[key] as? NSNumber)?.boolValue ?? (raw[key] as? NSString)?.boolValue ?? false }
        var result = DrawingSettings()
        result.units = (raw["WDUnits"] as? String).flatMap(DocumentUnit.init(rawValue:)) ?? .points
        result.snapToPoints = flag("WDSnapToPoints")
        result.snapToEdges = flag("WDSnapToEdges")
        result.snapToGrid = flag("WDSnapToGrid")
        result.dynamicGuides = flag("WDDynamicGuides")
        result.showGrid = flag("WDShowGrid")
        result.isolateActiveLayer = flag("WDIsolateActiveLayer")
        result.outlineMode = flag("WDOutlineMode")
        result.rulersVisible = flag("WDRulersVisible")
        if let spacing = (raw["WDGridSpacing"] as? NSNumber)?.doubleValue, spacing >= 1 { result.gridSpacing = spacing }
        return result
    }

    mutating func element(_ legacy: LegacyElement) -> Element? {
        let content: Element.Content
        switch legacy {
        case let text as LegacyTextPath:
            let path = pathData(text)
            guard !path.nodes.isEmpty else { return nil }
            let run = TextRun(text: text.text, fontName: text.fontName, fontSize: text.fontSize,
                              startOffset: text.startOffset, transform: transform(text.transform))
            content = .textOnPath(path, run, style(text, fillRule: text.fillRule))
        case let path as LegacyPath:
            let data = pathData(path)
            guard !data.nodes.isEmpty else { return nil }
            var converted = style(path, fillRule: path.fillRule)
            if path.reversed { converted.stroke = converted.stroke?.swappingArrows }
            content = .path(data, converted)
        case let compound as LegacyCompoundPath:
            let paths = compound.subpaths.map(pathData).filter { !$0.nodes.isEmpty }
            guard !paths.isEmpty else { return nil }
            var converted = style(compound, fillRule: compound.fillRule)
            if compound.subpaths.allSatisfy(\.reversed) { converted.stroke = converted.stroke?.swappingArrows }
            content = .compoundPath(paths, converted)
        case let text as LegacyText:
            let box = TextBox(text: text.text, fontName: text.fontName, fontSize: text.fontSize,
                              alignment: TextAlign(rawValue: text.alignment) ?? .left,
                              width: max(1, text.width), transform: transform(text.transform))
            content = .text(box, style(text, fillRule: 0))
        case let image as LegacyImage:
            guard let data = image.imageData?.data, let asset = asset(data) else { return nil }
            let id = ImageID(hashing: asset.data)
            images[id] = asset
            content = .image(id, transform(image.transform))
        case let group as LegacyGroup:
            content = .group(group.elements.compactMap { element($0) })
        default:
            return nil
        }

        var result = Element(content: content, opacity: min(1, max(0, legacy.opacity)),
                             blendMode: InkBlendMode(rawValue: legacy.blendMode) ?? .normal)
        if let shadow = legacy.shadow, let color = shadow.color {
            result.shadow = DropShadow(color: self.color(color), radius: shadow.radius, offset: shadow.offset, angle: shadow.angle)
        }
        return result
    }

    func pathData(_ path: LegacyPath) -> PathData {
        var nodes = path.nodes.compactMap { node -> BezierNode? in
            let v = node.values
            guard v.count == 6 else { return nil }
            return BezierNode(inPoint: Vec2(v[0], v[1]), anchor: Vec2(v[2], v[3]), outPoint: Vec2(v[4], v[5]))
        }
        if path.reversed { nodes = nodes.reversed().map { $0.flipped() } }
        return PathData(nodes: nodes, closed: path.closed)
    }

    mutating func style(_ legacy: LegacyStylable, fillRule: Int) -> Style {
        var result = Style()
        result.fillRule = fillRule == 1 ? .evenOdd : .nonZero
        result.fillTransform = legacy.fillTransform.flatMap { ft in
            guard ft.start.count == 2, ft.end.count == 2 else { return nil }
            return FillTransform(start: Vec2(ft.start[0], ft.start[1]), end: Vec2(ft.end[0], ft.end[1]),
                                 transform: transform(ft.transform))
        }
        switch legacy.fill {
        case let value as LegacyColor:
            result.fill = .color(color(value))
        case let value as LegacyGradient:
            let gradient = gradient(value)
            // Gradients saved before gradient text existed have no placement;
            // the legacy app rendered them as their first colour.
            result.fill = result.fillTransform == nil ? .color(gradient.color(at: 0)) : .gradient(gradient)
        default:
            result.fill = nil
        }
        if let stroke = legacy.stroke, stroke.width > 0 {
            result.stroke = LineStyle(width: stroke.width,
                                      cap: LineCap(rawValue: stroke.cap) ?? .butt,
                                      join: LineJoin(rawValue: stroke.join) ?? .miter,
                                      color: stroke.color.map(color) ?? .black,
                                      dash: stroke.dash,
                                      startArrow: ArrowheadKind(rawValue: stroke.startArrow),
                                      endArrow: ArrowheadKind(rawValue: stroke.endArrow))
        }
        if !legacy.masked.isEmpty {
            result.masked = legacy.masked.compactMap { element($0) }
        }
        return result
    }

    func color(_ c: LegacyColor) -> InkColor {
        InkColor(hue: c.hue, saturation: c.saturation, brightness: c.brightness, alpha: c.alpha)
    }

    func gradient(_ g: LegacyGradient) -> InkGradient {
        InkGradient(kind: g.type == 1 ? .radial : .linear,
                    stops: g.stops.compactMap { stop in stop.color.map { GradientStop(color: color($0), ratio: stop.ratio) } })
    }

    func transform(_ v: [Double]) -> Transform {
        guard v.count == 6 else { return .identity }
        return Transform(a: v[0], b: v[1], c: v[2], d: v[3], tx: v[4], ty: v[5])
    }

    func asset(_ data: Data) -> ImageAsset? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Double,
              let height = properties[kCGImagePropertyPixelHeight] as? Double else { return nil }
        // Orientations 5 to 8 rotate by a quarter turn.
        let orientation = properties[kCGImagePropertyOrientation] as? Int ?? 1
        let size = orientation >= 5 ? Size2(height, width) : Size2(width, height)
        let type = CGImageSourceGetType(source).flatMap { UTType($0 as String) }
        return ImageAsset(data: data, pixelSize: size, mimeType: type?.preferredMIMEType ?? "image/png")
    }
}
