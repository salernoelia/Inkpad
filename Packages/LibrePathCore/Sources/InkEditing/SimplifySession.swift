import Foundation
import InkGeometry
import InkModel

/// Outlines being redrawn with fewer anchors. The drawing is only changed when the session ends,
/// so that trying out amounts leaves one step to undo.
public struct SimplifySession: Equatable, Sendable {
    /// How far the new outlines may stray, from 0 for barely to 100 for a rough sketch.
    public var amount: Double
    public var keepsCorners = true
    public internal(set) var anchorsBefore = 0
    public internal(set) var anchorsAfter = 0

    struct Target: Equatable, Sendable {
        var id: ElementID
        var contours: [PathData]
        /// The anchors picked in each contour. Without any, the whole outline is redrawn.
        var picked: [Int: Set<Int>]
        var result: [PathData]
        var diagonal: Double
    }
    var targets: [Target] = []

    /// Whether the outlines have no anchor to spare at this amount.
    public var isAlreadySimple: Bool { anchorsAfter >= anchorsBefore }

    /// The share of an object's diagonal by which its outline may move: 0.02 % to 5 %, in even steps for the eye.
    static func share(_ amount: Double) -> Double { 0.0002 * pow(250, min(100, max(0, amount)) / 100) }

    /// The amount that lets an object of this size stray by `tolerance`.
    static func amount(tolerance: Double, diagonal: Double) -> Double {
        guard diagonal > 0, tolerance > 0 else { return 50 }
        return min(100, max(0, 100 * log(tolerance / diagonal / 0.0002) / log(250)))
    }

    mutating func recompute() {
        anchorsBefore = 0
        anchorsAfter = 0
        for index in targets.indices {
            let target = targets[index]
            let simplifier = PathSimplifier(tolerance: target.diagonal * Self.share(amount), keepsCorners: keepsCorners)
            targets[index].result = target.contours.enumerated().map { number, contour in
                if target.picked.isEmpty { return simplifier.simplified(contour) }
                return simplifier.simplified(contour, between: target.picked[number] ?? [])
            }
            anchorsBefore += target.contours.reduce(0) { $0 + $1.nodes.count }
            anchorsAfter += targets[index].result.reduce(0) { $0 + $1.nodes.count }
        }
    }
}

extension Editor {
    /// The outlines that could do with fewer anchors: whole ones, or those with a stretch picked.
    private var simplifiable: [(element: Element, picked: [Int: Set<Int>])] {
        func outlines(_ element: Element) -> [Element] {
            switch element.content {
            case .path, .compoundPath: [element]
            case .group(let children): children.flatMap(outlines)
            default: []
            }
        }
        let picked = Dictionary(grouping: selection.nodes, by: \.element)
        return selectedElements.flatMap(outlines).compactMap { element in
            let contours = element.contours
            var stretches: [Int: Set<Int>] = [:]
            if !picked.isEmpty {
                for ref in picked[element.id] ?? [] { stretches[ref.contour, default: []].insert(ref.node) }
                stretches = stretches.filter { PathSimplifier.stretch(of: contours[$0.key], between: $0.value) != nil }
                guard !stretches.isEmpty else { return nil }
            }
            return contours.contains { $0.nodes.count > 2 } ? (element, stretches) : nil
        }
    }

    var canSimplify: Bool { !simplifiable.isEmpty }

    /// Opens at an amount whose changes are too small to see at this zoom level.
    public func beginSimplifySession() {
        guard simplifySession == nil else { return }
        finishPenPath()
        cancelGesture()
        let targets = simplifiable.compactMap { element, picked -> SimplifySession.Target? in
            let contours = element.contours
            guard let box = Rect.union(contours.map(\.bounds)) else { return nil }
            return SimplifySession.Target(id: element.id, contours: contours, picked: picked, result: contours,
                                          diagonal: Vec2(box.width, box.height).length)
        }
        guard let largest = targets.map(\.diagonal).max() else { return }
        var session = SimplifySession(amount: SimplifySession.amount(tolerance: 0.5 / viewScale, diagonal: largest))
        session.targets = targets
        session.recompute()
        simplifySession = session
        hovered = Hover()
        refreshSimplifyPreview()
    }

    public func setSimplify(amount: Double? = nil, keepsCorners: Bool? = nil) {
        guard var session = simplifySession else { return }
        if let amount { session.amount = min(100, max(0, amount)) }
        if let keepsCorners { session.keepsCorners = keepsCorners }
        guard session != simplifySession else { return }
        session.recompute()
        simplifySession = session
        refreshSimplifyPreview()
    }

    /// Ends the session. Doing something else keeps the new outlines, as its tick does.
    public func finishSimplifySession(apply: Bool = true) {
        guard let session = simplifySession else { return }
        simplifySession = nil
        cancelGesture()
        var change = ChangeSet()
        change.dirty = previewBounds()
        change.selectionChanged = true
        change.toolStateChanged = true
        preview = Preview()
        if apply, !session.isAlreadySimple {
            liveShape = nil
            edit("Simplify Path") {
                for target in session.targets where target.result != target.contours {
                    drawing.modify(target.id) { $0.setContours(target.result) }
                }
                // The picked anchors have made way for others.
                selection.nodes = []
            }
        }
        notify(change)
    }

    /// Drops a session whose outlines are gone or no longer what it started from.
    func sanitizeSimplifyState() {
        guard let session = simplifySession else { return }
        if session.targets.contains(where: { drawing.find($0.id)?.contours != $0.contours }) {
            simplifySession = nil
            preview = Preview()
        } else {
            refreshSimplifyPreview()
        }
    }

    /// Keeps the canvas in step with the session.
    func refreshSimplifyPreview() {
        guard let session = simplifySession else { return }
        var change = ChangeSet()
        change.dirty = previewBounds()
        var next = Preview()
        for target in session.targets {
            guard let topID = drawing.topLevelID(of: target.id),
                  var top = next.replacements[topID] ?? drawing.element(topID) else { continue }
            top.modify(target.id) { $0.setContours(target.result) }
            next.replacements[topID] = top
        }
        preview = next
        change.dirty = Rect.union(change.dirty, previewBounds())
        change.selectionChanged = true
        change.toolStateChanged = true
        notify(change)
    }

    /// The old outlines, faintly, and the anchors that are left.
    func appendSimplified(color: InkColor, to result: inout [OverlayPrimitive]) {
        guard let session = simplifySession else { return }
        var faint = color
        faint.alpha *= 0.45
        for target in session.targets {
            let placement = self.placement(of: target.id)
            func placed(_ contour: PathData) -> PathData {
                PathData(nodes: contour.nodes.compactMap(placement.place), closed: contour.closed)
            }
            for contour in target.contours { result.append(.outline(placed(contour), faint)) }
            guard session.anchorsAfter <= Self.anchorLimit else { continue }
            for node in target.result.flatMap({ placed($0).nodes }) {
                result.append(.anchor(node.anchor, selected: false, color))
            }
        }
    }
}
