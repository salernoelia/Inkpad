import Foundation
import InkGeometry

/// Pixels in sRGB, four bytes each, with colours that are not multiplied by their alpha.
public struct PixelBuffer: Hashable, Sendable {
    public var width: Int
    public var height: Int
    public var rgba: [UInt8]

    public init(width: Int, height: Int, rgba: [UInt8]) {
        precondition(rgba.count == width * height * 4)
        self.width = width
        self.height = height
        self.rgba = rgba
    }
}

/// How an image becomes shapes. Lengths are for an image 1000 pixels long, so that a small copy of
/// an image comes out like the large one.
public struct TraceOptions: Hashable, Sendable {
    public static let colorRange = 2...16

    /// How many colours to use, or nil for as many as the image needs.
    public var colors: Int?
    /// From 0 for a rough outline to 100 for every bump.
    public var detail = 60.0
    /// From 0 for hard corners to 100 for round shapes.
    public var smoothness = 40.0
    /// Areas of fewer pixels than this join their surroundings.
    public var specks = 12.0
    /// Leaves white out, as paper is.
    public var ignoresWhite = false
    /// Pure black on white.
    public var isMonochrome = false
    /// Calms the grain of a photo first.
    public var denoises = false
    /// Shapes meet at their edges instead of lying on top of each other.
    public var abuts = false

    public init() {}
}

public enum TracePreset: CaseIterable, Hashable, Sendable {
    case automatic, logo, sketch, photo, blackAndWhite

    public var options: TraceOptions {
        var o = TraceOptions()
        switch self {
        case .automatic: break
        case .logo: (o.colors, o.detail, o.smoothness, o.specks, o.ignoresWhite) = (6, 75, 25, 20, true)
        case .sketch: (o.colors, o.detail, o.smoothness, o.specks, o.ignoresWhite, o.isMonochrome) = (2, 65, 65, 10, true, true)
        case .photo: (o.colors, o.detail, o.smoothness, o.specks, o.denoises) = (14, 45, 55, 30, true)
        case .blackAndWhite: (o.colors, o.detail, o.smoothness, o.specks, o.ignoresWhite, o.isMonochrome) = (2, 75, 25, 8, true, true)
        }
        return o
    }

    /// The preset these are the settings of, if nothing was changed since.
    public init?(_ options: TraceOptions) {
        guard let match = Self.allCases.first(where: { $0.options == options }) else { return nil }
        self = match
    }
}

public struct TraceColor: Hashable, Sendable {
    public var red, green, blue: Double

    public init(red: Double, green: Double, blue: Double) {
        self.red = red
        self.green = green
        self.blue = blue
    }
}

public struct TraceResult: Hashable, Sendable {
    /// All shapes of one colour, to be filled with the even-odd rule.
    public struct Layer: Hashable, Sendable {
        public var color: TraceColor
        public var contours: [PathData]

        public init(color: TraceColor, contours: [PathData]) {
            self.color = color
            self.contours = contours
        }
    }

    /// From back to front, in pixels of the image traced.
    public var layers: [Layer]
    public var size: Size2

    public init(layers: [Layer], size: Size2) {
        self.layers = layers
        self.size = size
    }

    public var anchorCount: Int { layers.reduce(0) { $0 + $1.contours.reduce(0) { $0 + $1.nodes.count } } }
}
