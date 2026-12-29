import Foundation
import InkEditing

extension EffectHandle {
    /// What the grip changes.
    public var title: String {
        switch self {
        case .bend: String(localized: "Bend")
        case .taperHorizontal: String(localized: "Horizontal taper")
        case .taperVertical: String(localized: "Vertical taper")
        case .twirl: String(localized: "Angle")
        case .corner: String(localized: "Corner Radius")
        case .distance: String(localized: "Distance")
        case .bloat, .amplitude, .node, .patch: String(localized: "Amount")
        }
    }
}
