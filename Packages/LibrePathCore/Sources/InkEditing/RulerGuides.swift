import Foundation
import InkGeometry
import InkModel

/// A guide line being placed or moved.
public struct GuideDrag: Equatable, Sendable {
    /// Which of the drawing's guides it was, or nil for a new one.
    public var index: Int?
    public var guide: RulerGuide
    /// Let go of here, it is taken away.
    public var discarding: Bool
    var point: Vec2
}

extension Editor {
    /// Guide lines that show and that things snap to. They belong to the page,
    /// so there are none while a pattern is edited.
    public var rulerGuides: [RulerGuide] {
        tileEdit == nil && drawing.settings.showsGuides ? drawing.settings.guides ?? [] : []
    }

    func guideIndex(at point: Vec2) -> Int? {
        let reach = Self.tolerance / viewScale
        return rulerGuides.enumerated()
            .map { (index: $0.offset, distance: abs($0.element.position - $0.element.axis.position(of: point))) }
            .filter { $0.distance <= reach }
            .min { $0.distance < $1.distance }?.index
    }

    public func beginGuide(_ axis: RulerGuide.Axis, at point: Vec2) {
        guard tileEdit == nil else { return }
        cancelGesture()
        guideDrag = GuideDrag(guide: RulerGuide(axis, at: axis.position(of: point)), discarding: true, point: point)
        moveGuide(to: point)
    }

    public func beginGuideMove(_ index: Int, at point: Vec2) {
        guard rulerGuides.indices.contains(index) else { return }
        guideDrag = GuideDrag(index: index, guide: rulerGuides[index], discarding: false, point: point)
        publishOverlay()
    }

    public func moveGuide(to point: Vec2) {
        guard var drag = guideDrag else { return }
        let axis = drag.guide.axis
        drag.point = point
        drag.guide.position = settled(axis.position(of: point), axis)
        drag.discarding = discardsGuide?(axis, point) ?? false
        guard drag != guideDrag else { return }
        guideDrag = drag
        publishOverlay()
    }

    public func dropGuide() {
        guard let drag = guideDrag else { return }
        guideDrag = nil
        var guides = drawing.settings.guides ?? []
        let name: String
        switch (drag.index, drag.discarding) {
        case (nil, true):
            publishOverlay()
            return
        case (nil, false):
            guides.append(drag.guide)
            name = "Add Guide"
        case (let index?, let discarding):
            guard guides.indices.contains(index) else { return }
            if discarding { guides.remove(at: index) } else { guides[index] = drag.guide }
            name = discarding ? "Remove Guide" : "Move Guide"
        }
        edit(name) {
            drawing.settings.guides = guides.isEmpty ? nil : guides
            // A line just placed is not to vanish.
            drawing.settings.showsGuides = true
        }
        publishOverlay()
    }

    public func cancelGuide() {
        guard guideDrag != nil else { return }
        guideDrag = nil
        publishOverlay()
    }

    public var canRemoveGuides: Bool { tileEdit == nil && drawing.settings.guides?.isEmpty == false }

    public func removeGuides() {
        guard canRemoveGuides else { return }
        edit("Remove Guides") { drawing.settings.guides = nil }
    }

    /// Rests on the edges and middle of the page, else on a round number.
    private func settled(_ value: Double, _ axis: RulerGuide.Axis) -> Double {
        let length = axis == .vertical ? drawing.size.width : drawing.size.height
        let reach = Self.tolerance / 2 / viewScale
        if let near = [0, length / 2, length].first(where: { abs($0 - value) <= reach }) { return near }
        if drawing.settings.snapToGrid {
            let spacing = drawing.settings.gridSpacing
            return (value / spacing).rounded() * spacing
        }
        let unit = drawing.settings.units.pointsPerUnit
        // The finest power of ten a finger can still tell apart.
        let step = unit * pow(10, log10(2 / (viewScale * unit)).rounded(.up))
        guard step > 0, step.isFinite else { return value }
        return (value / step).rounded() * step
    }

    // MARK: Snapping

    /// The guide line nearest one of `values` and how far away it is.
    func guideOffset(_ axis: RulerGuide.Axis, _ values: [Double]) -> Double? {
        let reach = Self.tolerance / viewScale
        return rulerGuides.filter { $0.axis == axis }
            .flatMap { guide in values.map { guide.position - $0 } }
            .filter { abs($0) <= reach }
            .min { abs($0) < abs($1) }
    }

    /// `snapped` with `point` pulled onto guide lines where it is near them.
    func onGuides(_ point: Vec2, else snapped: Vec2) -> Vec2 {
        guard !rulerGuides.isEmpty else { return snapped }
        return Vec2(guideOffset(.vertical, [point.x]).map { point.x + $0 } ?? snapped.x,
                    guideOffset(.horizontal, [point.y]).map { point.y + $0 } ?? snapped.y)
    }

    /// `snapped` with a move of `bounds` by `delta` lined up with guide lines.
    func onGuides(moving bounds: Rect, by delta: Vec2, else snapped: Vec2) -> Vec2 {
        guard !rulerGuides.isEmpty else { return snapped }
        let moved = bounds.offsetBy(delta)
        var result = snapped
        // A move held to one direction stays on its line.
        if delta.x != 0, let x = guideOffset(.vertical, [moved.minX, moved.midX, moved.maxX]) { result.x = delta.x + x }
        if delta.y != 0, let y = guideOffset(.horizontal, [moved.minY, moved.midY, moved.maxY]) { result.y = delta.y + y }
        return result
    }

    // MARK: Overlay

    func appendRulerGuides(to result: inout [OverlayPrimitive]) {
        for guide in guideLayout?.guides(on: drawing.size) ?? [] { result.append(.rulerGuide(guide, active: true)) }
        for (index, guide) in (guideLayout?.replaces == true ? [] : rulerGuides).enumerated() where index != guideDrag?.index || guideDrag == nil {
            result.append(.rulerGuide(guide, active: false))
        }
        guard let drag = guideDrag, !drag.discarding else { return }
        result.append(.rulerGuide(drag.guide, active: true))
        let settings = drawing.settings
        let value = drag.guide.position / settings.units.pointsPerUnit
        let text = value.formatted(.number.precision(.fractionLength(0...2)))
        let at = drag.guide.axis == .vertical ? Vec2(drag.guide.position, drag.point.y) : Vec2(drag.point.x, drag.guide.position)
        result.append(.note(at, "\(text) \(settings.units.abbreviation)"))
    }
}
