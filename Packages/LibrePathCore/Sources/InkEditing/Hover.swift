import InkGeometry
import InkModel

/// What lies under a pointer that is over the canvas but not pressed.
struct Hover: Equatable {
    var element: ElementID?
    var point: Vec2?
    var color: InkColor?
}

extension Editor {
    /// Shows what a click at `point` would pick. Pass nil when the pointer
    /// leaves the canvas.
    public func hover(at point: Vec2?) {
        var next = Hover()
        if let point, hoverShowsTarget, let pick = pickElement(at: point) {
            next.element = tool == .eyedropper ? pick.leaf : pick.element
            if tool == .eyedropper, let color = drawing.find(pick.leaf)?.style?.sampleColor {
                next.point = point
                next.color = color
            }
        }
        guard next != hovered else { return }
        hovered = next
        publishOverlay()
    }

    private var hoverShowsTarget: Bool {
        switch tool {
        case .warp, .width, .select, .lassoSelect, .lineSelect, .directSelect, .scale, .rotate, .scissors, .addAnchor, .eyedropper: true
        default: false
        }
    }

    /// Draws a freehand stroke ahead to where the pointer is expected to be,
    /// which hides input latency. Predictions are never committed.
    public func predict(_ points: [Vec2]) {
        guard !points.isEmpty, tool != .eraser, let gesture, case .stroke(let recorded) = gesture.kind else { return }
        // The hand is expected to go on as it did.
        let last = recorded.last
        let ahead = points.enumerated().map { index, point in
            StrokeSample(point, pressure: last?.pressure ?? 1, time: (last?.time ?? 0) + Double(index + 1) / 120)
        }
        if let live = gesture.live {
            live.predict(ahead)
            return notifyLiveStroke(live)
        }
        let stale = previewBounds()
        let samples = recorded + ahead
        preview.additions = mirrored([freehand(PathData(points: samples.map(\.point), closed: false), samples,
                                               stylus: gesture.stylus, fill: tool == .closedFreehand)])
        var change = ChangeSet()
        change.dirty = Rect.union(stale, previewBounds())
        change.selectionChanged = true
        notify(change)
    }
}

extension Style {
    /// The colour that best stands for this style.
    fileprivate var sampleColor: InkColor? {
        switch fill {
        case .color(let color): color
        case .gradient(let gradient): gradient.stops.first?.color
        case .pattern, nil: stroke?.color
        }
    }
}
