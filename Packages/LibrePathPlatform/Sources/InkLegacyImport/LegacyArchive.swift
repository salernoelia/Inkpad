import Foundation

// Shim classes that stand in for the legacy Objective-C model while decoding a
// keyed archive. Each only reads the values the converter needs; back
// references from elements to their layer and group are never decoded.

/// Points, sizes and transforms were archived by UIKit as strings such as
/// `{1, 2}` and `[1, 0, 0, 1, 5, 6]`, which macOS cannot decode natively.
func legacyNumbers(_ value: String?) -> [Double] {
    guard let value else { return [] }
    return value.split(whereSeparator: { "{}[], ".contains($0) }).compactMap { Double($0) }.filter(\.isFinite)
}

class LegacyObject: NSObject, NSCoding {
    override init() { super.init() }
    required init?(coder: NSCoder) {
        super.init()
        decode(coder)
    }

    func decode(_ coder: NSCoder) {}
    func encode(with coder: NSCoder) {}

    func string(_ coder: NSCoder, _ key: String) -> String? {
        coder.containsValue(forKey: key) ? coder.decodeObject(forKey: key) as? String : nil
    }

    func number(_ coder: NSCoder, _ key: String, default fallback: Double) -> Double {
        guard coder.containsValue(forKey: key) else { return fallback }
        let value = Double(coder.decodeFloat(forKey: key))
        return value.isFinite ? value : fallback
    }

    func array<T>(_ coder: NSCoder, _ key: String, of type: T.Type) -> [T] {
        guard coder.containsValue(forKey: key), let raw = coder.decodeObject(forKey: key) as? NSArray else { return [] }
        return raw.compactMap { $0 as? T }
    }
}

final class LegacyColor: LegacyObject {
    var hue = 0.0, saturation = 0.0, brightness = 0.0, alpha = 1.0
    override func decode(_ coder: NSCoder) {
        hue = number(coder, "WDHueKey", default: 0)
        saturation = number(coder, "WDSaturationKey", default: 0)
        brightness = number(coder, "WDBrightnessKey", default: 0)
        alpha = number(coder, "WDAlphaKey", default: 1)
    }
}

/// Layer highlight colours were archived as `UIColor`.
final class LegacyUIColor: LegacyObject {
    var red = 0.1, green = 0.5, blue = 1.0, alpha = 1.0
    override func decode(_ coder: NSCoder) {
        if coder.containsValue(forKey: "UIRed") {
            red = number(coder, "UIRed", default: red)
            green = number(coder, "UIGreen", default: green)
            blue = number(coder, "UIBlue", default: blue)
            alpha = number(coder, "UIAlpha", default: 1)
        } else if coder.containsValue(forKey: "UIWhite") {
            red = number(coder, "UIWhite", default: 0)
            green = red
            blue = red
            alpha = number(coder, "UIAlpha", default: 1)
        }
    }
}

final class LegacyGradientStop: LegacyObject {
    var color: LegacyColor?
    var ratio = 0.0
    override func decode(_ coder: NSCoder) {
        color = coder.decodeObject(forKey: "WDStopColorKey") as? LegacyColor
        ratio = number(coder, "WDStopRatioKey", default: 0)
    }
}

final class LegacyGradient: LegacyObject {
    var type = 0
    var stops: [LegacyGradientStop] = []
    override func decode(_ coder: NSCoder) {
        type = Int(coder.decodeInt32(forKey: "WDGradientTypeKey"))
        stops = array(coder, "WDGradientStopsKey", of: LegacyGradientStop.self)
    }
}

final class LegacyFillTransform: LegacyObject {
    var start: [Double] = [], end: [Double] = [], transform: [Double] = []
    override func decode(_ coder: NSCoder) {
        start = legacyNumbers(string(coder, "WDFillTransformStartKey"))
        end = legacyNumbers(string(coder, "WDFillTransformEndKey"))
        transform = legacyNumbers(string(coder, "WDFillTransformTransformKey"))
    }
}

final class LegacyShadow: LegacyObject {
    var color: LegacyColor?
    var radius = 0.0, offset = 0.0, angle = 0.0
    override func decode(_ coder: NSCoder) {
        color = coder.decodeObject(forKey: "WDShadowColorKey") as? LegacyColor
        radius = number(coder, "WDShadowRadiusKey", default: 0)
        offset = number(coder, "WDShadowOffsetKey", default: 0)
        angle = number(coder, "WDShadowAngleKey", default: 0)
    }
}

final class LegacyStrokeStyle: LegacyObject {
    var color: LegacyColor?
    var width = 0.0
    var cap = 0, join = 0
    var dash: [Double] = []
    var startArrow = "", endArrow = ""
    override func decode(_ coder: NSCoder) {
        color = coder.decodeObject(forKey: "WDColorKey") as? LegacyColor
        width = number(coder, "WDWeightKey", default: 0)
        cap = Int(coder.decodeInt32(forKey: "WDCapKey"))
        join = Int(coder.decodeInt32(forKey: "WDJoinKey"))
        dash = array(coder, "WDDashPatternKey", of: NSNumber.self).map(\.doubleValue)
        startArrow = string(coder, "WDStartArrowKey") ?? ""
        endArrow = string(coder, "WDEndArrowKey") ?? ""
    }
}

final class LegacyBezierNode: LegacyObject {
    /// in x/y, anchor x/y, out x/y
    var values: [Double] = []
    override func decode(_ coder: NSCoder) {
        var length = 0
        guard let bytes = coder.decodeBytes(forKey: "WDPointArrayKey", returnedLength: &length), length >= 24 else { return }
        values = (0..<6).map { i in
            var bits: UInt32 = 0
            for b in 0..<4 { bits = bits << 8 | UInt32(bytes[i * 4 + b]) }
            let value = Double(Float(bitPattern: bits))
            return value.isFinite ? value : 0
        }
    }
}

class LegacyElement: LegacyObject {
    var opacity = 1.0
    var blendMode = 0
    var shadow: LegacyShadow?
    override func decode(_ coder: NSCoder) {
        // Elements and layers share this key name.
        opacity = number(coder, "WDOpacityKey", default: 1)
        if coder.containsValue(forKey: "WDBlendModeKey") { blendMode = Int(coder.decodeInt32(forKey: "WDBlendModeKey")) }
        if coder.containsValue(forKey: "WDShadowKey") { shadow = coder.decodeObject(forKey: "WDShadowKey") as? LegacyShadow }
    }
}

class LegacyStylable: LegacyElement {
    var fill: AnyObject?
    var fillTransform: LegacyFillTransform?
    var stroke: LegacyStrokeStyle?
    var masked: [LegacyElement] = []
    override func decode(_ coder: NSCoder) {
        super.decode(coder)
        fill = coder.decodeObject(forKey: "WDFillKey") as AnyObject?
        fillTransform = coder.decodeObject(forKey: "WDFillTransformKey") as? LegacyFillTransform
        stroke = coder.decodeObject(forKey: "WDStrokeKey") as? LegacyStrokeStyle
        masked = array(coder, "WDMaskedElementsKey", of: LegacyElement.self)
    }
}

class LegacyAbstractPath: LegacyStylable {
    var fillRule = 0
    override func decode(_ coder: NSCoder) {
        super.decode(coder)
        fillRule = coder.decodeInteger(forKey: "WDFillRuleKey")
    }
}

class LegacyPath: LegacyAbstractPath {
    var nodes: [LegacyBezierNode] = []
    var closed = false
    var reversed = false
    override func decode(_ coder: NSCoder) {
        super.decode(coder)
        nodes = array(coder, "WDNodesKey", of: LegacyBezierNode.self)
        closed = coder.decodeBool(forKey: "WDClosedKey")
        reversed = coder.decodeBool(forKey: "WDReversedPathKey")
    }
}

final class LegacyCompoundPath: LegacyAbstractPath {
    var subpaths: [LegacyPath] = []
    override func decode(_ coder: NSCoder) {
        super.decode(coder)
        subpaths = array(coder, "WDSubpathsKey", of: LegacyPath.self)
    }
}

final class LegacyText: LegacyStylable {
    var text = "", fontName = "Helvetica"
    var fontSize = 24.0, width = 100.0
    var alignment = 0
    var transform: [Double] = []
    override func decode(_ coder: NSCoder) {
        super.decode(coder)
        text = string(coder, "WDTextKey") ?? ""
        fontName = string(coder, "WDFontNameKey") ?? "Helvetica"
        fontSize = number(coder, "WDFontSizeKey", default: 24)
        width = number(coder, "WDWidthKey", default: 100)
        alignment = Int(coder.decodeInt32(forKey: "WDAlignmentKey"))
        transform = legacyNumbers(string(coder, "WDTransformKey"))
    }
}

final class LegacyTextPath: LegacyPath {
    var text = "", fontName = "Helvetica"
    var fontSize = 24.0, startOffset = 0.0
    var transform: [Double] = []
    override func decode(_ coder: NSCoder) {
        super.decode(coder)
        text = string(coder, "WDTextKey") ?? ""
        fontName = string(coder, "WDFontNameKey") ?? "Helvetica"
        fontSize = number(coder, "WDFontSizeKey", default: 24)
        startOffset = number(coder, "WDTextPathStartOffsetKey", default: 0)
        transform = legacyNumbers(string(coder, "WDTransformKey"))
    }
}

final class LegacyImageData: LegacyObject {
    var data = Data()
    override func decode(_ coder: NSCoder) {
        data = coder.decodeObject(forKey: "WDDataKey") as? Data ?? Data()
    }
}

final class LegacyImage: LegacyElement {
    var imageData: LegacyImageData?
    var transform: [Double] = []
    override func decode(_ coder: NSCoder) {
        super.decode(coder)
        imageData = coder.decodeObject(forKey: "WDImageDataKey") as? LegacyImageData
        transform = legacyNumbers(string(coder, "WDTransformKey"))
    }
}

final class LegacyGroup: LegacyElement {
    var elements: [LegacyElement] = []
    override func decode(_ coder: NSCoder) {
        super.decode(coder)
        elements = array(coder, "WDGroupElements", of: LegacyElement.self)
    }
}

final class LegacyLayer: LegacyObject {
    var elements: [LegacyElement] = []
    var name = "Layer"
    var visible = true, locked = false
    var opacity = 1.0
    var highlight: LegacyUIColor?
    override func decode(_ coder: NSCoder) {
        elements = array(coder, "WDElementsKey", of: LegacyElement.self)
        name = string(coder, "WDNameKey") ?? "Layer"
        visible = coder.containsValue(forKey: "WDVisibleKey") ? coder.decodeBool(forKey: "WDVisibleKey") : true
        locked = coder.decodeBool(forKey: "WDLockedKey")
        opacity = number(coder, "WDOpacityKey", default: 1)
        if coder.containsValue(forKey: "WDHighlightColorKey") {
            highlight = coder.decodeObject(forKey: "WDHighlightColorKey") as? LegacyUIColor
        }
    }
}

final class LegacyDrawing: LegacyObject {
    var dimensions: [Double] = []
    var layers: [LegacyLayer] = []
    var activeLayer: LegacyLayer?
    var settings: [String: Any] = [:]
    override func decode(_ coder: NSCoder) {
        dimensions = legacyNumbers(string(coder, "WDDimensionsKey"))
        layers = array(coder, "WDLayersKey", of: LegacyLayer.self)
        activeLayer = coder.decodeObject(forKey: "WDActiveLayerKey") as? LegacyLayer
        if let raw = coder.decodeObject(forKey: "WDSettingsKey") as? NSDictionary {
            for (key, value) in raw {
                if let key = key as? String { settings[key] = value }
            }
        }
    }
}
