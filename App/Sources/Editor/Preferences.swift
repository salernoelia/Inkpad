import Foundation
import InkGeometry
import InkModel

/// Names of the stored preferences that more than one place reads, and how a new drawing begins.
enum Preferences {
    static let showsActionBar = "showsActionBar"
    static let asksForPage = "asksForPage"
    static let pageWidth = "newPageWidth", pageHeight = "newPageHeight", pageUnits = "newPageUnits"
    static let rulers = "newDrawingRulers", grid = "newDrawingGrid"
    static let snapPoints = "newDrawingSnapPoints", snapEdges = "newDrawingSnapEdges", snapGrid = "newDrawingSnapGrid"
    static let dynamicGuides = "newDrawingDynamicGuides"

    /// An empty drawing set up as the preferences say. Without any, it asks for its page.
    static func newDrawing(_ defaults: UserDefaults = .standard) -> Drawing {
        var drawing = LibrePathDocument().drawing
        drawing.settings.rulersVisible = defaults.bool(forKey: rulers)
        drawing.settings.showGrid = defaults.bool(forKey: grid)
        drawing.settings.snapToPoints = defaults.bool(forKey: snapPoints)
        drawing.settings.snapToEdges = defaults.bool(forKey: snapEdges)
        drawing.settings.snapToGrid = defaults.bool(forKey: snapGrid)
        drawing.settings.dynamicGuides = defaults.bool(forKey: dynamicGuides)
        if defaults.object(forKey: asksForPage) as? Bool == false {
            drawing.settings.awaitsSetup = nil
            let width = defaults.double(forKey: pageWidth), height = defaults.double(forKey: pageHeight)
            let allowed = Drawing.minimumDimension...Drawing.maximumDimension
            if allowed.contains(width), allowed.contains(height) { drawing.size = Size2(width, height) }
            // Points are what the settings show until something else is picked.
            drawing.settings.units = defaults.string(forKey: pageUnits).flatMap(DocumentUnit.init) ?? .points
        }
        return drawing
    }
}
