import InkModel

extension InkBlendMode {
    /// The name stored in `inkpad:blendMode`, as the legacy app writes it.
    var inkpadName: String {
        switch self {
        case .normal: "Normal"
        case .multiply: "Multiply"
        case .screen: "Screen"
        case .overlay: "Overlay"
        case .darken: "Darken"
        case .lighten: "Lighten"
        case .colorDodge: "Color Dodge"
        case .colorBurn: "Color Burn"
        case .softLight: "Soft Light"
        case .hardLight: "Hard Light"
        case .difference: "Difference"
        case .exclusion: "Exclusion"
        case .hue: "Hue"
        case .saturation: "Saturation"
        case .color: "Color"
        case .luminosity: "Luminosity"
        }
    }

    init?(inkpadName: String) {
        guard let match = Self.allCases.first(where: { $0.inkpadName == inkpadName }) else { return nil }
        self = match
    }
}
