import Foundation
import InkGeometry
import InkModel

/// Actions on picked anchors: connecting, merging, cutting and spacing them.
extension Editor {
    struct PickedNode {
        var ref: NodeRef
        var node: BezierNode
        var path: PathData

        /// The first or last anchor of a contour left open.
        var isEnd: Bool {
            !path.closed && path.nodes.count > 1 && (ref.node == 0 || ref.node == path.nodes.count - 1)
        }

        /// Whether a segment already runs between the two.
        func neighbors(_ other: PickedNode) -> Bool {
            guard ref.element == other.ref.element, ref.contour == other.ref.contour else { return false }
            let apart = abs(ref.node - other.ref.node)
            return apart == 1 || (path.closed && apart == path.nodes.count - 1)
        }

        func sharesContour(with other: PickedNode) -> Bool {
            ref.element == other.ref.element && ref.contour == other.ref.contour
        }
    }

    /// The picked anchors of plain paths, in a settled order.
    var pickedNodes: [PickedNode] {
        selection.nodes
            .sorted { ($0.element.raw, $0.contour, $0.node) < ($1.element.raw, $1.contour, $1.node) }
            .compactMap(picked)
    }

    private func picked(_ ref: NodeRef) -> PickedNode? {
        guard let element = drawing.find(ref.element), isPlainPath(element) else { return nil }
        let contours = element.contours
        guard contours.indices.contains(ref.contour),
              contours[ref.contour].nodes.indices.contains(ref.node) else { return nil }
        return PickedNode(ref: ref, node: contours[ref.contour].nodes[ref.node], path: contours[ref.contour])
    }

    private func isPlainPath(_ element: Element) -> Bool {
        switch element.content {
        case .path, .compoundPath: true
        default: false
        }
    }

    // MARK: Connect

    /// Whether two ends can be run together: not the two of a single segment.
    private func canJoin(_ a: PickedNode, _ b: PickedNode) -> Bool {
        a.isEnd && b.isEnd && a.ref != b.ref && (!a.sharesContour(with: b) || a.path.nodes.count > 2)
    }

    var canConnectAnchors: Bool {
        let nodes = pickedNodes
        switch nodes.count {
        case 0:
            return false
        case 1:
            return nodes[0].isEnd && nodes[0].path.nodes.count > 2
        case 2:
            let (a, b) = (nodes[0], nodes[1])
            return canJoin(a, b) || (!a.neighbors(b) && a.node.anchor.distance(to: b.node.anchor) > 1e-6)
        default:
            let ends = nodes.filter(\.isEnd)
            return ends.indices.contains { i in ends.indices.contains { canJoin(ends[i], ends[$0]) } }
        }
    }

    /// Runs picked ends together, nearest first. Two anchors that are not both
    /// ends get a straight line drawn between them instead.
    func connectAnchors() {
        guard canConnectAnchors else { return }
        let nodes = pickedNodes
        if nodes.count == 1 {
            let ref = nodes[0].ref
            edit("Close Path") {
                drawing.modify(ref.element) { element in
                    var contours = element.contours
                    contours[ref.contour] = contours[ref.contour].closing()
                    element.setContours(contours)
                }
                selection.nodes = []
            }
        } else if nodes.count == 2, !canJoin(nodes[0], nodes[1]) {
            bridge(nodes[0], nodes[1])
        } else {
            edit("Connect Points") {
                var waiting = nodes.filter(\.isEnd).map(\.node.anchor)
                var owners = Set(nodes.map(\.ref.element))
                var results: Set<ElementID> = []
                while let (a, b) = nearestPair(at: waiting, in: owners) {
                    let kept = join(a, b)
                    for gone in [a.ref.element, b.ref.element] where gone != kept {
                        owners.remove(gone)
                        results.remove(gone)
                    }
                    results.insert(kept)
                    for anchor in [a.node.anchor, b.node.anchor] {
                        if let i = waiting.firstIndex(of: anchor) { waiting.remove(at: i) }
                    }
                }
                selection = Selection(elements: Set(results.compactMap { drawing.topLevelID(of: $0) }))
            }
        }
    }

    /// The two ends closest to each other among those standing at `anchors`.
    private func nearestPair(at anchors: [Vec2], in owners: Set<ElementID>) -> (PickedNode, PickedNode)? {
        var ends: [PickedNode] = []
        for id in owners.sorted(by: { $0.raw < $1.raw }) {
            for (c, contour) in (drawing.find(id)?.contours ?? []).enumerated() where !contour.closed {
                for n in Set([0, contour.nodes.count - 1]).sorted() where anchors.contains(contour.nodes[n].anchor) {
                    if let end = picked(NodeRef(element: id, contour: c, node: n)) { ends.append(end) }
                }
            }
        }
        var best: (pair: (PickedNode, PickedNode), distance: Double)?
        for i in ends.indices {
            for j in ends.indices.dropFirst(i + 1) where canJoin(ends[i], ends[j]) {
                let distance = ends[i].node.anchor.distance(to: ends[j].node.anchor)
                if distance < best?.distance ?? .infinity { best = ((ends[i], ends[j]), distance) }
            }
        }
        return best?.pair
    }

    /// Joins two ends without moving either, and returns the element that holds
    /// the result: the front one of the two, whose look it keeps.
    private func join(_ a: PickedNode, _ b: PickedNode) -> ElementID {
        if a.sharesContour(with: b) {
            drawing.modify(a.ref.element) { element in
                var contours = element.contours
                contours[a.ref.contour] = contours[a.ref.contour].closing()
                if contours.count == 1 {
                    let source = element
                    element.takePath(contours[0], from: [source])
                } else {
                    element.setContours(contours)
                }
            }
            return a.ref.element
        }
        // Turned so that the first ends where the second starts.
        let head = a.ref.node == 0 ? a.path.reversed() : a.path
        let tail = b.ref.node == 0 ? b.path : b.path.reversed()
        var nodes = head.nodes
        var rest = tail.nodes
        if let last = nodes.last, let first = rest.first, last.anchor.distance(to: first.anchor) < 1e-4 {
            nodes[nodes.count - 1] = BezierNode(inPoint: last.inPoint, anchor: last.anchor, outPoint: first.outPoint)
            rest.removeFirst()
        }
        let merged = PathData(nodes: nodes + rest, closed: false)

        if a.ref.element == b.ref.element {
            drawing.modify(a.ref.element) { element in
                var contours = element.contours
                contours[a.ref.contour] = merged
                contours.remove(at: b.ref.contour)
                setContours(contours, of: &element)
            }
            return a.ref.element
        }
        let order = drawing.allElements.flatMap(leaves).map(\.id)
        let aInFront = (order.firstIndex(of: a.ref.element) ?? 0) > (order.firstIndex(of: b.ref.element) ?? 0)
        let (front, back) = aInFront ? (a, b) : (b, a)
        var others = drawing.find(back.ref.element)?.contours ?? []
        others.remove(at: back.ref.contour)
        let sources = [a, b].compactMap { drawing.find($0.ref.element) }
        drawing.modify(front.ref.element) { element in
            var contours = element.contours
            contours[front.ref.contour] = merged
            if contours.count == 1, others.isEmpty {
                element.takePath(merged, from: sources)
            } else {
                setContours(contours + others, of: &element)
            }
        }
        drawing.removeAnywhere([back.ref.element])
        return front.ref.element
    }

    /// Like `Element.setContours`, but turns a path into a compound path and
    /// back as the number of contours asks.
    private func setContours(_ contours: [PathData], of element: inout Element) {
        guard let style = element.style, !contours.isEmpty else { return }
        element.content = contours.count == 1 ? .path(contours[0], style) : .compoundPath(contours, style)
    }

    private func bridge(_ a: PickedNode, _ b: PickedNode) {
        guard let owner = drawing.find(a.ref.element) else { return }
        var line = styled(.line(from: a.node.anchor, to: b.node.anchor), fill: false)
        if let stroke = owner.style?.visibleStroke { line.style?.stroke = stroke.plain }
        let front = [a, b].compactMap { drawing.topLevelID(of: $0.ref.element) }
            .compactMap { id in drawing.position(of: id).map { (id, $0) } }
            .max { ($0.1.layer, $0.1.index) < ($1.1.layer, $1.1.index) }
        edit("Connect Points") {
            let added = drawing.assigningNewIDs(to: line)
            if let front {
                drawing.insert(added, after: front.0)
            } else {
                _ = drawing.append(added)
            }
            selection = Selection(elements: [added.id])
        }
    }

    // MARK: Merge

    var canMergeAnchors: Bool {
        let nodes = pickedNodes
        guard nodes.count == 2 else { return false }
        return nodes[0].neighbors(nodes[1]) ? nodes[0].path.nodes.count > 2 : canJoin(nodes[0], nodes[1])
    }

    /// Makes one anchor of two, halfway between them.
    func mergeAnchors() {
        guard canMergeAnchors else { return }
        let nodes = pickedNodes
        var (a, b) = (nodes[0], nodes[1])
        let middle = Vec2.midpoint(a.node.anchor, b.node.anchor)
        edit("Merge Points") {
            var holder = a.ref.element
            var contour = a.ref.contour
            if a.neighbors(b) {
                // `a` comes first along the path, across the seam too.
                if a.path.closed, a.ref.node == 0, b.ref.node == a.path.nodes.count - 1, a.path.nodes.count > 2 {
                    swap(&a, &b)
                }
                let merged = BezierNode(inPoint: a.node.inPoint + (middle - a.node.anchor), anchor: middle,
                                        outPoint: b.node.outPoint + (middle - b.node.anchor))
                drawing.modify(holder) { element in
                    var contours = element.contours
                    contours[contour].nodes[a.ref.node] = merged
                    contours[contour].nodes.remove(at: b.ref.node)
                    element.setContours(contours)
                }
            } else {
                for end in [a, b] {
                    drawing.modify(end.ref.element) { element in
                        var contours = element.contours
                        contours[end.ref.contour].nodes[end.ref.node] =
                            end.node.transformed(.translation(middle - end.node.anchor))
                        element.setContours(contours)
                    }
                }
                guard let first = picked(a.ref), let second = picked(b.ref) else { return }
                holder = join(first, second)
            }
            selection.elements = [drawing.topLevelID(of: holder) ?? holder]
            selection.nodes = []
            let contours = drawing.find(holder)?.contours ?? []
            for (c, path) in contours.enumerated() {
                if let n = path.nodes.firstIndex(where: { $0.anchor.distance(to: middle) < 1e-6 }) {
                    contour = c
                    selection.nodes = [NodeRef(element: holder, contour: contour, node: n)]
                    break
                }
            }
        }
    }

    // MARK: Cut and add

    /// The picked anchors of each contour.
    private var pickedByContour: [(element: ElementID, contour: Int, path: PathData, nodes: Set<Int>)] {
        var result: [(element: ElementID, contour: Int, path: PathData, nodes: Set<Int>)] = []
        for item in pickedNodes {
            if let last = result.indices.last, result[last].element == item.ref.element,
               result[last].contour == item.ref.contour {
                result[last].nodes.insert(item.ref.node)
            } else {
                result.append((item.ref.element, item.ref.contour, item.path, [item.ref.node]))
            }
        }
        return result
    }

    var canSplitAtAnchors: Bool {
        pickedByContour.contains { $0.path.splitting(atNodes: $0.nodes) != [$0.path] }
    }

    func splitAtAnchor() {
        let groups = pickedByContour
        guard canSplitAtAnchors else { return }
        let before = snapshot
        var results: Set<ElementID> = []
        // Backwards, so that the contours still to be cut keep their places.
        for group in groups.reversed() {
            let pieces = group.path.splitting(atNodes: group.nodes)
            guard pieces != [group.path], cut(group.element, contour: group.contour, into: pieces) else { continue }
            results.formUnion(selection.elements)
        }
        selection = Selection(elements: results)
        commit("Split Path", from: before)
    }

    /// Segments with both their ends picked.
    private func pickedSegments(_ path: PathData, _ nodes: Set<Int>) -> [Int] {
        (0..<path.segmentCount).filter { nodes.contains($0) && nodes.contains(($0 + 1) % path.nodes.count) }
    }

    var canInsertAnchor: Bool {
        if selection.nodes.count == 1 { return pickedNodes.first.map { $0.path.segmentCount > 0 } ?? false }
        return pickedByContour.contains { !pickedSegments($0.path, $0.nodes).isEmpty }
    }

    /// Halfway along each picked segment. A lone anchor gets one after it, or
    /// before it at the end of an open path.
    func insertAnchor() {
        guard canInsertAnchor else { return }
        let alone = selection.nodes.count == 1
        let groups = pickedByContour
        edit("Add Anchor") {
            var added: Set<NodeRef> = []
            for group in groups {
                let segments = alone
                    ? [min(group.nodes.first!, group.path.segmentCount - 1)] : pickedSegments(group.path, group.nodes)
                guard !segments.isEmpty else { continue }
                var path = group.path
                for segment in segments.reversed() { path = path.insertingNode(segment: segment, at: 0.5).path }
                drawing.modify(group.element) { element in
                    var contours = element.contours
                    contours[group.contour] = path
                    element.setContours(contours)
                }
                for (before, segment) in segments.enumerated() {
                    added.insert(NodeRef(element: group.element, contour: group.contour, node: segment + before + 1))
                }
            }
            selection.nodes = added
        }
    }
}

extension PathData {
    /// Opens or divides the contour at every one of `indices`.
    func splitting(atNodes indices: Set<Int>) -> [PathData] {
        var cuts = indices.filter(nodes.indices.contains).sorted()
        guard let first = cuts.first else { return [self] }
        var path = self
        if closed {
            path = splitting(atNode: first)[0]
            cuts = cuts.dropFirst().map { $0 - first }
        }
        var pieces: [PathData] = []
        var taken = 0
        for cut in cuts where cut > taken && cut < path.nodes.count - 1 {
            pieces.append(PathData(nodes: Array(path.nodes[taken...cut]), closed: false))
            taken = cut
        }
        pieces.append(taken == 0 ? path : PathData(nodes: Array(path.nodes[taken...]), closed: false))
        return pieces
    }
}
