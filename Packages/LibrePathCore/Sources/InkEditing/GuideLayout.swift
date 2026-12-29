import Foundation
import InkGeometry
import InkModel

/// Guide lines set out over the whole page: an inset along its borders, and columns and rows
/// within that.
public struct GuideLayout: Equatable, Sendable {
    /// How far in from every border, in points.
    public var margin: Double
    public var columns = 1
    public var rows = 1
    /// Space between two columns or rows, in points.
    public var gutter = 0.0
    /// Lines through the middle of the page.
    public var centered = false
    /// Takes the guides there are away.
    public var replaces = false

    public static let counts = 1...12

    public init(margin: Double = 0, columns: Int = 1, rows: Int = 1, gutter: Double = 0, centered: Bool = false) {
        self.margin = margin
        self.columns = columns
        self.rows = rows
        self.gutter = gutter
        self.centered = centered
    }

    public func guides(on size: Size2) -> [RulerGuide] {
        lines(over: size.width, count: columns).map { RulerGuide(.vertical, at: $0) }
            + lines(over: size.height, count: rows).map { RulerGuide(.horizontal, at: $0) }
    }

    private func lines(over length: Double, count: Int) -> [Double] {
        // The borders never meet, nor do gutters eat up what they are between.
        let margin = min(max(0, margin), length * 0.45)
        let inner = length - 2 * margin
        var lines = margin > 0 ? [margin, length - margin] : []
        if count > 1 {
            let gutter = min(max(0, gutter), inner / Double(count) * 0.9)
            let share = (inner - gutter * Double(count - 1)) / Double(count)
            for i in 1..<count {
                let end = margin + Double(i) * share + Double(i - 1) * gutter
                lines += gutter > 0 ? [end, end + gutter] : [end]
            }
        }
        if centered { lines.append(length / 2) }
        return lines.sorted().reduce(into: []) { result, line in
            if result.last.map({ line - $0 > 1e-6 }) ?? true { result.append(line) }
        }
    }
}

extension Editor {
    public var canLayOutGuides: Bool { tileEdit == nil }

    /// Starts on a layout that shows on the page until it is finished.
    public func beginGuideLayout() {
        guard canLayOutGuides, guideLayout == nil else { return }
        finishPenPath()
        cancelGesture()
        // About a twentieth of the page, in a round number of its units.
        let unit = drawing.settings.units.pointsPerUnit
        let inset = min(drawing.size.width, drawing.size.height) / 20 / unit
        let step = pow(10, log10(max(inset, 1e-3)).rounded(.down))
        guideLayout = GuideLayout(margin: (inset / step).rounded() * step * unit)
        publishToolState()
    }

    public func setGuideLayout(_ layout: GuideLayout) {
        guard guideLayout != nil, guideLayout != layout else { return }
        guideLayout = layout
        publishToolState()
    }

    public func finishGuideLayout(apply: Bool = true) {
        guard let layout = guideLayout else { return }
        guideLayout = nil
        if apply {
            let kept = layout.replaces ? [] : drawing.settings.guides ?? []
            let new = layout.guides(on: drawing.size).filter { line in
                !kept.contains { $0.axis == line.axis && abs($0.position - line.position) < 1e-6 }
            }
            if !new.isEmpty || layout.replaces {
                edit("Guide Layout") {
                    drawing.settings.guides = kept + new
                    if kept.isEmpty, new.isEmpty { drawing.settings.guides = nil }
                    drawing.settings.showsGuides = true
                }
            }
        }
        publishToolState()
    }
}
