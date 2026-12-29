import InkGeometry
import InkModel

/// A freehand stroke that selects. Closed, it is a lasso and takes what it
/// surrounds or touches; open, it takes only what it crosses.
struct Sweep {
    private let points: [Vec2]
    private let area: PathData?
    let bounds: Rect

    init?(_ stroke: [Vec2], closed: Bool) {
        guard stroke.count > 1, let bounds = Rect.bounding(stroke) else { return nil }
        points = closed ? stroke + [stroke[0]] : stroke
        area = closed ? PathData(points: stroke, closed: true) : nil
        self.bounds = bounds
    }

    func surrounds(_ point: Vec2) -> Bool {
        bounds.contains(point) && area?.contains(point) == true
    }

    func touches(_ path: PathData) -> Bool {
        if let first = path.nodes.first?.anchor, surrounds(first) { return true }
        for index in 0..<path.segmentCount {
            let segment = path.segment(index)
            guard segment.controlBounds.intersects(bounds) else { continue }
            let outline = segment.flattened(tolerance: 0.25)
            for (a, b) in zip(outline, outline.dropFirst()) {
                for (p, q) in zip(points, points.dropFirst())
                where BezierSegment.lineIntersection(p, q, a, b) != nil {
                    return true
                }
            }
        }
        return false
    }

    /// Images and text boxes count wherever the stroke runs over them.
    func covers(_ frame: PathData) -> Bool {
        touches(frame) || frame.contains(points[0])
    }
}
