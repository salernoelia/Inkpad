import Foundation
import InkGeometry
import InkModel

/// The mirror or repeat being set up with its widget.
public struct ReplicaSession: Equatable, Sendable {
    /// Objects about to be repeated. Empty while an existing replica or the
    /// drawing guide is adjusted.
    public var sources: [ElementID]
    /// The replica in the drawing being adjusted.
    public var existing: ElementID?
    public var replicator: Replicator
    /// Keeps the copies linked when applied; otherwise they become ordinary
    /// objects.
    public var live = false
    /// Set once the widget or a setting has been used.
    public var touched = false

    public var isGuide: Bool
    /// What an existing replica was set to when its adjusting began.
    var initial: Replicator?
}

/// Symmetry that everything drawn lands inside.
public struct SymmetryGuide: Equatable, Sendable {
    public var replicator: Replicator
    /// The replica collecting what has been drawn, once something has.
    public var element: ElementID?
}

public enum MirrorMode: String, Hashable, Sendable, CaseIterable {
    case mirror, rotate, kaleidoscope
}

public enum RepeatMode: String, Hashable, Sendable, CaseIterable {
    case grid, radial
}

public enum ReplicaHandle: Hashable, Sendable {
    case origin, angle
    case columns, rows, spacing
    case center, sweep
}

extension ToolKind {
    public var replicates: Bool { self == .mirror || self == .repeating }
}

extension Replicator {
    public var mirrorMode: MirrorMode? {
        guard case .symmetry(_, _, let order, let reflect) = layout else { return nil }
        if !reflect { return .rotate }
        return order > 2 ? .kaleidoscope : .mirror
    }

    public var repeatMode: RepeatMode? {
        switch layout {
        case .grid: .grid
        case .radial: .radial
        case .symmetry: nil
        }
    }
}

extension Drawing {
    /// A replica written out as ordinary objects, replicas inside it included.
    func expanded(_ element: Element) -> Element {
        guard let children = element.children else { return element }
        let inner = children.map { expanded($0) }
        var result = element
        guard let replicator = element.replicator else {
            result.setChildren(inner)
            return result
        }
        let transforms = replicator.transforms
        var copies: [[Element]] = Array(repeating: [], count: transforms.count)
        for source in inner {
            var shape = source
            var kept = Array(transforms.indices)
            if replicator.join, let path = shape.path, case .path = shape.content {
                var welded = path
                for axis in Self.weldingAxes(replicator) {
                    let mirror = Replicator.reflection(origin: axis.origin, angle: axis.direction.angle)
                    guard let next = welded.welded(across: mirror, tolerance: 1) else { continue }
                    welded = next
                    // The welded shape equals its own image, so copies that only
                    // differ by this mirroring are one.
                    var unique: [Int] = []
                    for i in kept where !unique.contains(where: {
                        mirror.concatenating(transforms[$0]).isClose(to: transforms[i])
                    }) {
                        unique.append(i)
                    }
                    kept = unique
                }
                shape.path = welded
            }
            for i in kept { copies[i].append(shape.transformed(transforms[i])) }
        }
        // The source paints last, as it does in the replica.
        result.content = .group(copies.reversed().flatMap { $0 })
        return result
    }

    /// The mirror lines that open paths can be welded across.
    private static func weldingAxes(_ replicator: Replicator) -> [(origin: Vec2, direction: Vec2)] {
        guard case .symmetry(_, _, let order, let reflect) = replicator.layout, reflect, order <= 2 else { return [] }
        return replicator.axes
    }
}

extension Transform {
    func isClose(to other: Transform) -> Bool {
        abs(a - other.a) + abs(b - other.b) + abs(c - other.c) + abs(d - other.d) < 1e-6
            && abs(tx - other.tx) + abs(ty - other.ty) < 1e-3
    }
}

extension Editor {
    // MARK: Session

    func beginReplicaSession() {
        guard tool.replicates, replicaSession == nil else { return }
        let mirroring = tool == .mirror
        let top = selectedTopLevel
        if top.count == 1, let replicator = top[0].replicator, replicator.isSymmetry == mirroring {
            replicaSession = ReplicaSession(sources: [], existing: top[0].id, replicator: replicator, isGuide: false)
        } else if !top.isEmpty, let bounds = geometry.bounds(of: top) {
            guard top.allSatisfy({ isEditable($0.id) }) else { return }
            replicaSession = ReplicaSession(
                sources: top.map(\.id), existing: nil,
                replicator: mirroring ? Self.newMirror(at: bounds.center) : Self.newGrid(for: bounds),
                isGuide: false)
        } else if mirroring {
            guard drawing.activeLayer.isEditable else {
                onRequest?(.explainBlockedLayer)
                return
            }
            let guide = guide ?? SymmetryGuide(replicator: Self.newMirror(at: drawing.bounds.center))
            self.guide = guide
            replicaSession = ReplicaSession(sources: [], existing: guide.element, replicator: guide.replicator,
                                            isGuide: true)
        }
        if let replicator = replicaSession?.replicator { replicaSession?.initial = replicator }
        refreshReplicaPreview()
    }

    static func newMirror(at point: Vec2) -> Replicator {
        Replicator(.symmetry(origin: point, angle: .pi / 2, order: 1, reflect: true))
    }

    static func newGrid(for bounds: Rect) -> Replicator {
        Replicator(.grid(columns: 3, rows: 1, step: Vec2(bounds.width + 12, bounds.height + 12), stagger: 0))
    }

    /// Ends the session. `apply` writes the copies out as ordinary objects,
    /// or links them if that was asked for. Without it, what was set up is kept
    /// linked, and only if anything was done to it.
    public func finishReplicaSession(apply: Bool = false) {
        guard let session = replicaSession else { return }
        replicaSession = nil
        clearReplicaPreview()
        if apply, !session.live, let id = session.existing, drawing.find(id)?.replicator != nil {
            if session.isGuide { guide = nil }
            edit(session.replicator.isSymmetry ? "Mirror" : "Repeat") { writeOut(id) }
            publishToolState()
            return
        }
        guard !session.sources.isEmpty, apply || session.touched else {
            publishToolState()
            return
        }
        let ids = Set(session.sources)
        let members = reachableLayers.flatMap(\.elements).filter { ids.contains($0.id) }
        guard !members.isEmpty else {
            publishToolState()
            return
        }
        let name = session.replicator.isSymmetry ? "Mirror" : "Repeat"
        edit(name) {
            let replica = Element(content: .replica(session.replicator, members))
            if session.live || !apply {
                if let id = collapse(members, into: replica) { selection = Selection(elements: [id]) }
            } else {
                var written = drawing.expanded(replica).children ?? []
                written = written.map { drawing.assigningNewIDs(to: $0) }
                if let top = members.last, let position = drawing.position(of: top.id) {
                    drawing.layers[position.layer].elements.insert(contentsOf: written, at: position.index + 1)
                    drawing.removeElements(ids)
                    selection = Selection(elements: Set(written.map(\.id)))
                }
            }
        }
        publishToolState()
    }

    /// Turns what was drawn inside the guide into ordinary objects and stops
    /// mirroring.
    public func applyGuide() {
        guard let id = guide?.element, drawing.find(id)?.replicator != nil else { return }
        cancelGesture()
        if replicaSession?.isGuide == true { replicaSession = nil }
        guide = nil
        edit("Mirror") { writeOut(id) }
        publishToolState()
    }

    /// Puts a replica's copies where it was, as objects of their own.
    private func writeOut(_ id: ElementID) {
        guard let element = drawing.find(id) else { return }
        let plain = drawing.expanded(element)
        // A group is only needed to carry what was set on the replica itself,
        // or to stay inside another object.
        guard element.opacity == 1, element.blendMode == .normal, element.shadow == nil, element.effects == nil,
              let position = drawing.position(of: id),
              drawing.layers[position.layer].elements[position.index].id == id else {
            let written = drawing.assigningNewIDs(to: plain)
            drawing.modify(id) { $0 = written }
            selection = Selection(elements: [written.id])
            return
        }
        var written = plain.children ?? []
        written = written.map { drawing.assigningNewIDs(to: $0) }
        drawing.layers[position.layer].elements.replaceSubrange(position.index...position.index, with: written)
        selection = Selection(elements: Set(written.map(\.id)))
    }

    /// Throws the setup away, and any changes made to an existing replica.
    /// What was drawn inside a guide stays.
    public func cancelReplicaSession() {
        guard let session = replicaSession else { return }
        cancelGesture()
        replicaSession = nil
        clearReplicaPreview()
        if session.isGuide { guide = nil }
        if let id = session.existing, let initial = session.initial,
           let current = drawing.find(id)?.replicator, current != initial {
            edit(initial.isSymmetry ? "Change Mirror" : "Change Repeat") {
                drawing.modify(id) { $0.replicator = initial }
            }
        }
        publishToolState()
    }

    public func exitGuide() {
        guide = nil
        if replicaSession?.isGuide == true { replicaSession = nil }
        publishToolState()
    }

    /// Changes the settings of the current session.
    public func setReplicator(_ replicator: Replicator) {
        guard var session = replicaSession, session.replicator != replicator else { return }
        cancelGesture()
        session.replicator = replicator
        session.touched = true
        replicaSession = session
        if session.isGuide { guide?.replicator = replicator }
        if let id = session.existing, drawing.find(id)?.replicator != nil {
            edit(replicator.isSymmetry ? "Change Mirror" : "Change Repeat") {
                drawing.modify(id) { $0.replicator = replicator }
            }
        }
        refreshReplicaPreview()
    }

    public func setReplicaLive(_ live: Bool) {
        replicaSession?.live = live
        replicaSession?.touched = true
        publishToolState()
    }

    public func setMirrorMode(_ mode: MirrorMode) {
        guard var replicator = replicaSession?.replicator,
              case .symmetry(let origin, let angle, let order, _) = replicator.layout else { return }
        let next: (order: Int, reflect: Bool) = switch mode {
        case .mirror: (min(2, order), true)
        case .rotate: (max(2, order), false)
        case .kaleidoscope: (max(3, order), true)
        }
        replicator.layout = .symmetry(origin: origin, angle: angle, order: next.order, reflect: next.reflect)
        setReplicator(replicator)
    }

    public func setRepeatMode(_ mode: RepeatMode) {
        guard let session = replicaSession, session.replicator.repeatMode != mode,
              let bounds = replicaSourceBounds() else { return }
        var replicator = session.replicator
        switch mode {
        case .grid:
            replicator.layout = Self.newGrid(for: bounds).layout
        case .radial:
            let center = bounds.center + Vec2(0, max(bounds.width, bounds.height) * 1.5)
            replicator.layout = .radial(center: center, count: 6, sweep: 2 * .pi)
        }
        setReplicator(replicator)
    }

    /// Bounds of what is being repeated, in the replicator's own space.
    func replicaSourceBounds() -> Rect? {
        guard let session = replicaSession else { return nil }
        let sources: [Element]
        if let id = session.existing, let element = drawing.find(id) {
            sources = element.children ?? []
        } else {
            sources = session.sources.compactMap { drawing.find($0) }
        }
        guard let inverse = session.replicator.frame.inverted() else { return nil }
        return geometry.bounds(of: sources.map { $0.transformed(inverse) })
    }

    /// Keeps the on-canvas copies in step with the session.
    func refreshReplicaPreview() {
        guard let session = replicaSession else { return }
        var next = Preview()
        if session.existing == nil, !session.sources.isEmpty {
            next.additions = copies(of: session)
        }
        preview = next
        var change = ChangeSet()
        change.dirty = previewBounds()
        change.selectionChanged = true
        change.toolStateChanged = true
        notify(change)
    }

    private func copies(of session: ReplicaSession) -> [Element] {
        let sources = session.sources.compactMap { drawing.find($0) }
        return session.replicator.transforms.dropFirst().reversed().flatMap { t in
            sources.map { $0.transformed(t) }
        }
    }

    private func clearReplicaPreview() {
        var change = ChangeSet()
        change.dirty = previewBounds()
        change.selectionChanged = true
        change.toolStateChanged = true
        preview = Preview()
        notify(change)
    }

    func publishToolState() {
        var change = ChangeSet()
        change.selectionChanged = true
        change.toolStateChanged = true
        notify(change)
    }

    /// Drops a session whose objects are gone, for instance after undo.
    func sanitizeReplicaState() {
        if let id = guide?.element {
            if let replicator = drawing.find(id)?.replicator {
                guide?.replicator = replicator
            } else {
                guide?.element = nil
            }
        }
        guard var session = replicaSession else { return }
        if let id = session.existing {
            if let replicator = drawing.find(id)?.replicator {
                session.replicator = replicator
            } else {
                replicaSession = nil
                return
            }
        } else if !session.isGuide, session.sources.contains(where: { drawing.find($0) == nil }) {
            replicaSession = nil
            return
        }
        replicaSession = session
    }

    // MARK: Widget

    /// Where the widget's grips are, in the document.
    func replicaHandles() -> [(handle: ReplicaHandle, point: Vec2)] {
        guard let session = replicaSession else { return [] }
        let replicator = session.replicator
        let frame = replicator.frame
        switch replicator.layout {
        case .symmetry(let origin, let angle, _, _):
            let center = frame.apply(origin)
            let direction = frame.applyVector(.polar(radius: 1, angle: angle)).normalized
            return [(.origin, center), (.angle, center + direction * (90 / viewScale))]
        case .grid(let columns, let rows, let step, _):
            guard let bounds = replicaSourceBounds() else { return [] }
            let right = Vec2(bounds.maxX + Double(columns - 1) * step.x + 18 / viewScale, bounds.midY)
            let bottom = Vec2(bounds.midX, bounds.maxY + Double(rows - 1) * step.y + 18 / viewScale)
            // Between the first copy and the source, dragged to open or close the gap.
            let spacing = bounds.center + step / 2
            return [(.columns, frame.apply(right)), (.rows, frame.apply(bottom)), (.spacing, frame.apply(spacing))]
        case .radial(let center, _, let sweep):
            guard let bounds = replicaSourceBounds() else { return [] }
            let arm = bounds.center - center
            let radius = arm.length + max(bounds.width, bounds.height) / 2 + 24 / viewScale
            let end = center + .polar(radius: radius, angle: arm.angle + sweep)
            return [(.center, frame.apply(center)), (.sweep, frame.apply(end))]
        }
    }

    func pickReplicaHandle(at point: Vec2) -> ReplicaHandle? {
        let reach = Self.nodeTolerance / viewScale
        return replicaHandles()
            .map { (handle: $0.handle, distance: $0.point.distance(to: point)) }
            .filter { $0.distance <= reach }
            .min { $0.distance < $1.distance }?.handle
    }

    /// The settings a drag of `handle` to `point` gives.
    func replicator(dragging handle: ReplicaHandle, of replicator: Replicator, from start: Vec2, to point: Vec2,
                    constrain: Bool) -> Replicator {
        guard let inverse = replicator.frame.inverted() else { return replicator }
        var result = replicator
        let local = inverse.apply(point)
        let delta = local - inverse.apply(start)
        switch replicator.layout {
        case .symmetry(let origin, let angle, let order, let reflect):
            if handle == .origin {
                let snapped = inverse.apply(snapAxisPoint(replicator.frame.apply(origin + delta)))
                result.layout = .symmetry(origin: snapped, angle: angle, order: order, reflect: reflect)
            } else {
                var turned = (local - origin).angle
                let step = Double.pi / 4
                let nearest = (turned / step).rounded() * step
                if constrain || abs(turned - nearest) < 0.05 { turned = nearest }
                result.layout = .symmetry(origin: origin, angle: turned, order: order, reflect: reflect)
            }
        case .grid(var columns, var rows, var step, let stagger):
            guard let bounds = replicaSourceBounds() else { break }
            switch handle {
            case .columns where abs(step.x) > 1:
                let span = (local.x - bounds.maxX) / step.x
                columns = max(1, min(Replicator.maximumSide, Int(span.rounded()) + 1))
            case .rows where abs(step.y) > 1:
                let span = (local.y - bounds.maxY) / step.y
                rows = max(1, min(Replicator.maximumSide, Int(span.rounded()) + 1))
            case .spacing:
                step = Vec2(step.x + delta.x * 2, step.y + delta.y * 2)
                if constrain {
                    let gap = step.x - bounds.width
                    step.y = bounds.height + gap
                }
                step = Vec2(max(2, step.x), max(2, step.y))
            default:
                break
            }
            result.layout = .grid(columns: columns, rows: rows, step: step, stagger: stagger)
        case .radial(let center, let count, let sweep):
            if handle == .center {
                let snapped = inverse.apply(snapAxisPoint(replicator.frame.apply(center + delta)))
                result.layout = .radial(center: snapped, count: count, sweep: sweep)
            } else if let bounds = replicaSourceBounds() {
                var turned = (local - center).angle - (bounds.center - center).angle
                while turned <= 0 { turned += 2 * .pi }
                while turned > 2 * .pi { turned -= 2 * .pi }
                let step = Double.pi / 4
                let nearest = (turned / step).rounded() * step
                if constrain || abs(turned - nearest) < 0.08 { turned = nearest }
                // Snapping down to nothing means all the way round.
                if turned < 0.01 { turned = 2 * .pi }
                result.layout = .radial(center: center, count: count, sweep: turned)
            }
        }
        return result
    }

    /// Anchors, the corners and middles of what is being repeated, and the
    /// centre of the page attract the axis.
    func snapAxisPoint(_ point: Vec2) -> Vec2 {
        let reach = Self.tolerance / viewScale
        var candidates = [drawing.bounds.center]
        func add(_ rect: Rect) {
            candidates += rect.corners
            candidates += [rect.center, Vec2(rect.midX, rect.minY), Vec2(rect.midX, rect.maxY),
                           Vec2(rect.minX, rect.midY), Vec2(rect.maxX, rect.midY)]
        }
        func visit(_ element: Element) {
            element.children?.forEach(visit)
            for contour in element.contours { candidates += contour.nodes.map(\.anchor) }
        }
        let geometry = self.geometry
        for element in surroundings {
            guard let bounds = boundsCache.bounds(of: element, geometry: geometry).geometric,
                  bounds.expanded(by: reach).contains(point) else { continue }
            visit(element)
        }
        if let id = replicaSession?.existing, let element = drawing.find(id) {
            if let bounds = geometry.bounds(of: element.children ?? []) { add(bounds) }
        } else if let bounds = geometry.bounds(of: (replicaSession?.sources ?? []).compactMap({ drawing.find($0) })) {
            add(bounds)
        }
        let nearest = candidates.min { $0.distance(to: point) < $1.distance(to: point) }
        if let nearest, nearest.distance(to: point) <= reach { return nearest }
        return drawing.settings.snapToGrid ? gridSnap(point) : point
    }

    // MARK: Drawing inside the guide

    private var guideTarget: ElementID? {
        guard let id = guide?.element, drawing.find(id)?.replicator != nil,
              let position = drawing.position(of: id),
              drawing.layers[position.layer].id == drawing.activeLayerID else { return nil }
        return id
    }

    /// Adds a newly drawn object, inside the guide's replica while there is one.
    func add(_ element: Element) -> ElementID {
        adoptPatterns(of: element)
        if !isUnfolded, focus != nil { return insideFocus { add(element) } }
        guard let guide else { return drawing.append(element) }
        let child = drawing.assigningNewIDs(to: element)
        if let id = guideTarget {
            drawing.modify(id) { $0.setChildren(($0.children ?? []) + [child]) }
        } else {
            let id = drawing.append(Element(content: .replica(guide.replicator, [])))
            drawing.modify(id) { $0.setChildren([child]) }
            self.guide?.element = id
        }
        return child.id
    }

    /// Shows what is being drawn with its copies.
    func mirrored(_ additions: [Element]) -> [Element] {
        guard let guide else { return additions }
        return additions.map { Element(content: .replica(guide.replicator, [$0])) }
    }

    // MARK: Commands

    /// The linked mirrors and repeats that are selected, or that the selection lies in, as what
    /// was just drawn inside one does.
    public var selectedReplicas: [Element] {
        let direct = selectedElements.filter { $0.replicator != nil }
        let holding = selectedTopLevel.filter { top in
            top.replicator != nil && !direct.contains { $0.id == top.id }
        }
        return direct + holding
    }

    /// Writes mirrors, repeats and patterns out as ordinary objects.
    func flattenObjects() {
        let replicas = selectedReplicas
        let painted = selectedElements.filter { $0.replicator == nil }
        edit("Flatten") {
            var selected = selection.elements
            for element in painted {
                guard let plain = fineGeometry.patternsWrittenOut(element) else { continue }
                selected.remove(element.id)
                selected.insert(replace(element.id, with: plain))
            }
            for replica in replicas {
                // As it is now, with what was just written inside it.
                guard let current = drawing.find(replica.id) else { continue }
                selected.subtract(current.allIDs)
                selected.insert(replace(current.id, with: drawing.expanded(current)))
            }
            selection = Selection(elements: selected)
        }
        endGuide(of: replicas)
    }

    /// Puts `element` where `id` is, under new ids, and gives back its own.
    func replace(_ id: ElementID, with element: Element) -> ElementID {
        let written = drawing.assigningNewIDs(to: element)
        drawing.modify(id) { $0 = written }
        return written.id
    }

    /// A guide whose mirror has been written out has nothing left to collect.
    func endGuide(of replicas: [Element]) {
        guard let id = guide?.element, replicas.contains(where: { $0.id == id }) else { return }
        guide = nil
        if replicaSession?.isGuide == true { replicaSession = nil }
        publishToolState()
    }

    /// Picks up the mirror or repeat that is selected, to change it on the canvas.
    public func editSelectedReplica() {
        guard let replicator = selectedReplicas.first?.replicator else { return }
        finishEffectSession()
        let wanted: ToolKind = replicator.isSymmetry ? .mirror : .repeating
        if tool == wanted { beginReplicaSession() } else { tool = wanted }
    }

    /// Takes the copies away, leaving what was repeated.
    func releaseReplicas() {
        let replicas = selectedReplicas
        edit("Release Copies") {
            var released = selection.elements
            for replica in replicas {
                let sources = replica.children ?? []
                released.subtract(replica.allIDs)
                released.formUnion(sources.map(\.id))
                if let position = drawing.position(of: replica.id) {
                    drawing.layers[position.layer].elements.replaceSubrange(position.index...position.index, with: sources)
                } else {
                    for source in sources.reversed() { drawing.insert(source, after: replica.id) }
                    drawing.removeAnywhere([replica.id])
                }
            }
            selection = Selection(elements: released)
        }
    }

    private func isEditable(_ id: ElementID) -> Bool {
        guard let position = drawing.locate(id)?.position else { return false }
        return drawing.layers[position.layer].isEditable
    }
}
