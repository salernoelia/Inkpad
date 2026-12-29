import Foundation
import InkGeometry
import InkModel

/// A stop of a stroke's width being dragged.
struct WidthDrag: Equatable {
    enum Part { case left, right, place }

    var element: ElementID
    var contour: Int
    /// The stroke as it was, with the stop that is dragged already in it.
    var stroke: LineStyle
    var stops: [WidthProfile.Stop]
    var index: Int
    var part: Part
    /// Whether the stop was put there by this drag.
    var isNew = false
}

extension Editor {
    /// How far the grips stand off the edges of the stroke, in screen points, so that those of a
    /// hairline can be told apart.
    private static let widthStandoff = 14.0
    /// Stops closer together than this on screen share one pair of grips until the view zooms in.
    private static let widthSpacing = 22.0

    private struct WidthHandle {
        var element: ElementID
        var contour: Int
        var index: Int
        var place: PathMeasure.Place
        var left: Vec2
        var right: Vec2
    }

    /// Paths whose widths can be edited where they are drawn.
    private func widthPaths(_ elements: [Element]) -> [Element] {
        elements.flatMap(leaves).filter { leaf in
            switch leaf.content {
            case .path, .compoundPath: leaf.style?.visibleStroke != nil && placement(of: leaf.id).isPlain
            default: false
            }
        }
    }

    private func widthHandles(_ elements: [Element]) -> [WidthHandle] {
        let standoff = Self.widthStandoff / viewScale
        return widthPaths(elements).flatMap { leaf -> [WidthHandle] in
            guard let stroke = leaf.style?.stroke, let stops = stroke.profile?.stops else { return [] }
            return leaf.contours.enumerated().flatMap { number, contour -> [WidthHandle] in
                let measure = PathMeasure(contour)
                let gap = Self.widthSpacing / viewScale / max(measure.length, 1e-9)
                var last = -Double.infinity
                return stops.enumerated().compactMap { index, stop in
                    let isEnd = index == stops.count - 1
                    guard isEnd || (stop.position - last >= gap && (index == 0 || 1 - stop.position >= gap)),
                          let place = measure.place(at: stop.position) else { return nil }
                    last = stop.position
                    return WidthHandle(element: leaf.id, contour: number, index: index, place: place,
                                       left: place.point + place.normal * (stroke.width / 2 * stop.left + standoff),
                                       right: place.point - place.normal * (stroke.width / 2 * stop.right + standoff))
                }
            }
        }
    }

    // MARK: Pointer

    func beganWidth(_ event: PointerEvent) -> Gesture.Kind {
        let reach = Self.nodeTolerance / viewScale
        var best: (drag: WidthDrag, distance: Double)?
        for handle in widthHandles(selectedElements) {
            guard let stroke = drawing.find(handle.element)?.style?.stroke, let stops = stroke.profile?.stops else { continue }
            for (part, point) in [(WidthDrag.Part.left, handle.left), (.right, handle.right), (.place, handle.place.point)] {
                let distance = point.distance(to: event.location)
                guard distance <= reach, distance < best?.distance ?? .infinity else { continue }
                best = (WidthDrag(element: handle.element, contour: handle.contour, stroke: stroke, stops: stops,
                                  index: handle.index, part: part), distance)
            }
        }
        if let best {
            guard event.tapCount >= 2 else { return .width(best.drag) }
            removeWidthStop(best.drag)
            return .none
        }

        guard let pick = pickElement(at: event.location), case .edge(let number, let segment, let t) = pick.part,
              let leaf = drawing.find(pick.leaf), let contour = leaf.contours.indices.contains(number) ? leaf.contours[number] : nil,
              !isBent(leaf), placement(of: leaf.id).isPlain else { return .tap }
        if case .textOnPath = leaf.content { return .tap }
        if !selection.contains(pick.element), !selection.contains(pick.leaf) {
            selection = Selection(elements: [pick.element])
            notifySelection()
        }
        // A shape without a line gets one, since that is what was asked to be wider.
        let stroke = leaf.style?.visibleStroke == nil ? defaults.stroke : leaf.style?.stroke ?? defaults.stroke
        let profile = stroke.profile ?? WidthProfile([.init(0, 1), .init(1, 1)])!
        let position = PathMeasure(contour).share(segment: segment, t: t)
        guard profile.stops.count < WidthProfile.maximumStops,
              let index = profile.stops.firstIndex(where: { $0.position > position }), index > 0,
              position - profile.stops[index - 1].position > 0.002, profile.stops[index].position - position > 0.002 else { return .tap }
        let factors = WidthProfile.Curve(profile).factors(at: position)
        var stops = profile.stops
        stops.insert(.init(position, left: factors.left, right: factors.right), at: index)
        let place = PathMeasure(contour).place(at: position)
        let isLeft = place.map { ($0.tangent).cross(event.location - $0.point) >= 0 } ?? true
        return .width(WidthDrag(element: leaf.id, contour: number, stroke: stroke, stops: stops, index: index,
                                part: isLeft ? .left : .right, isNew: true))
    }

    /// The stroke with the stop where the pointer has taken it.
    func dragged(_ drag: WidthDrag, _ g: Gesture, _ event: PointerEvent) -> LineStyle {
        var stops = drag.stops
        guard let contours = drawing.find(drag.element)?.contours, contours.indices.contains(drag.contour) else { return drag.stroke }
        let measure = PathMeasure(contours[drag.contour])
        if drag.part == .place {
            // The ends of the line stay at its ends.
            guard drag.index > 0, drag.index < stops.count - 1,
                  let location = contours[drag.contour].nearest(to: event.location) else { return drag.stroke }
            var share = measure.share(segment: location.segment, t: location.t)
            let near = Self.tolerance / 2 / viewScale / max(measure.length, 1e-9)
            for mark in [0.25, 0.5, 0.75] where abs(share - mark) < near { share = mark }
            let gap = 0.002
            stops[drag.index].position = min(stops[drag.index + 1].position - gap, max(stops[drag.index - 1].position + gap, share))
        } else if let place = measure.place(at: stops[drag.index].position), drag.stroke.width > 0 {
            func distance(_ point: Vec2) -> Double {
                let offset = place.tangent.cross(point - place.point)
                // A new stop is pulled wider from either side; a grip belongs to its own.
                return drag.isNew ? abs(offset) : (drag.part == .left ? offset : -offset)
            }
            let change = (distance(event.location) - distance(g.start)) / (drag.stroke.width / 2)
            let left = max(0, stops[drag.index].left + change), right = max(0, stops[drag.index].right + change)
            if event.modifiers.alternate {
                if drag.part == .left { stops[drag.index].left = left } else { stops[drag.index].right = right }
            } else {
                stops[drag.index].left = left
                stops[drag.index].right = right
            }
        }
        return Self.stroke(drag.stroke, stops)
    }

    /// Widths beyond what a profile holds make the whole stroke wider and the others smaller in turn.
    private static func stroke(_ stroke: LineStyle, _ stops: [WidthProfile.Stop]) -> LineStyle {
        var result = stroke
        var stops = stops
        let widest = stops.reduce(0) { max($0, $1.widest) }
        if widest > WidthProfile.maximumFactor {
            result.width *= widest
            for i in stops.indices {
                stops[i].left /= widest
                stops[i].right /= widest
            }
        }
        result.profile = WidthProfile(stops)
        return result
    }

    func widthPreview(_ drag: WidthDrag, _ g: Gesture, _ event: PointerEvent) -> Preview {
        let stroke = dragged(drag, g, event)
        return replacing(drag.element) { $0.style?.stroke = stroke }
    }

    func endWidth(_ drag: WidthDrag, _ g: Gesture) {
        if g.moved {
            applyPreview()
        } else {
            preview = Preview()
            // A tap leaves a stop to work with, and the line as wide as it was.
            if drag.isNew { drawing.modify(drag.element) { $0.style?.stroke = Self.stroke(drag.stroke, drag.stops) } }
        }
        commit(drag.isNew && !g.moved ? "Add Width Point" : "Change Width", from: g.before)
    }

    /// Takes a stop away. One at an end, which has to stay, goes back to the plain width.
    private func removeWidthStop(_ drag: WidthDrag) {
        var stops = drag.stops
        if drag.index == 0 || drag.index == stops.count - 1 {
            stops[drag.index].left = 1
            stops[drag.index].right = 1
        } else {
            stops.remove(at: drag.index)
        }
        edit("Remove Width Point") {
            let profile = WidthProfile(stops)
            drawing.modify(drag.element) { $0.style?.stroke?.profile = profile?.isUniform == true ? nil : profile }
        }
    }

    // MARK: Overlay

    func appendWidths(_ shown: [Element], colors: [ElementID: InkColor], to result: inout [OverlayPrimitive]) {
        guard tool == .width else { return }
        let color = drawing.activeLayer.highlightColor
        for handle in widthHandles(shown) {
            result.append(.gradientAxis(handle.left, handle.right))
            result.append(.anchor(handle.place.point, selected: true, colors[handle.element] ?? color))
            result.append(.grip(handle.left))
            result.append(.grip(handle.right))
        }
        guard let gesture, gesture.moved, case .width(let drag) = gesture.kind,
              let leaf = shown.flatMap(leaves).first(where: { $0.id == drag.element }), let stroke = leaf.style?.stroke,
              let stops = stroke.profile?.stops, stops.indices.contains(drag.index) else { return }
        let stop = stops[drag.index]
        let text = drag.part == .place ? stop.position.formatted(.percent.precision(.fractionLength(0)))
            : (stroke.width / 2 * (stop.left + stop.right)).formatted(.number.precision(.fractionLength(0...1))) + " pt"
        result.append(.note(gesture.current, text))
    }
}
