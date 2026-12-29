import Foundation
import InkGeometry
import InkModel

/// An effect being set up on the canvas. The drawing is only changed when the
/// session ends, so that all of it is one step to undo.
public struct EffectSession: Equatable, Sendable {
    /// The object with the effect. Several objects share one cage and are
    /// grouped when the session ends.
    public var members: [ElementID]
    public var stack: EffectStack
    /// The effect the cage and the bar are about.
    public var effect: EffectID
    /// Set once anything has been changed.
    public var touched = false
    /// What the object had before.
    var initial: EffectStack?

    public var kind: Effect.Kind? { stack.effects.first { $0.id == effect }?.kind }

    mutating func setKind(_ kind: Effect.Kind) {
        guard let index = stack.effects.firstIndex(where: { $0.id == effect }) else { return }
        stack.effects[index].kind = kind
        stack.effects[index].enabled = true
    }
}

public enum EffectHandle: Hashable, Sendable {
    case bend, taperHorizontal, taperVertical
    /// A point of the mesh, or the area around a place in the unit box.
    case node(Int), patch(Vec2)
    case twirl, bloat, corner(Int), amplitude, distance
}

extension Effect.Kind {
    /// A sensible start for an object of this size.
    public enum Template: String, CaseIterable, Hashable, Sendable {
        case warp, freeDistort, twirl, puckerBloat, roundCorners, zigzag, roughen, tweak, offset
    }

    public static func starting(_ template: Template, for box: Rect?) -> Effect.Kind {
        let size = max(1, box.map { min($0.width, $0.height) > 0 ? min($0.width, $0.height) : max($0.width, $0.height) } ?? 100)
        func rounded(_ value: Double) -> Double { max(0.5, (value * 2).rounded() / 2) }
        return switch template {
        case .warp: .warp(Warp(.arc))
        case .freeDistort: .envelope(Envelope(columns: 1, rows: 1))
        case .twirl: .twirl(angle: .pi / 3)
        case .puckerBloat: .puckerBloat(amount: 0.3)
        case .roundCorners: .roundCorners(radius: rounded(size * 0.2))
        case .zigzag: .zigzag(amplitude: rounded(size * 0.06), ridges: 4, smooth: false)
        case .roughen: .roughen(size: rounded(size * 0.03), detail: 12, smooth: false, seed: 1)
        case .tweak: .tweak(amount: Vec2(rounded(size * 0.05), rounded(size * 0.05)), seed: 1)
        case .offset: .offset(distance: rounded(size * 0.05), join: .round)
        }
    }

    public var template: Template {
        switch self {
        case .warp: .warp
        case .envelope: .freeDistort
        case .twirl: .twirl
        case .puckerBloat: .puckerBloat
        case .roundCorners: .roundCorners
        case .zigzag: .zigzag
        case .roughen: .roughen
        case .tweak: .tweak
        case .offset: .offset
        }
    }

    /// The same effect with settings that change nothing, where it has any.
    var atRest: Effect.Kind {
        switch self {
        case .warp(let warp): .warp(Warp(warp.style, bend: 0, axis: warp.axis))
        case .envelope(let mesh): .envelope(Envelope(columns: mesh.columns, rows: mesh.rows))
        case .twirl: .twirl(angle: 0)
        case .roughen(_, let detail, let smooth, let seed): .roughen(size: 0, detail: detail, smooth: smooth, seed: seed)
        case .zigzag(_, let ridges, let smooth): .zigzag(amplitude: 0, ridges: ridges, smooth: smooth)
        case .puckerBloat: .puckerBloat(amount: 0)
        case .tweak(_, let seed): .tweak(amount: .zero, seed: seed)
        case .roundCorners: .roundCorners(radius: 0)
        case .offset(_, let join): .offset(distance: 0, join: join)
        }
    }
}

extension Editor {
    // MARK: Session

    /// Starts on what is selected. `effect` picks one of the effects an object
    /// already has; otherwise the last one is taken, or a new one is made.
    public func beginEffectSession(_ effect: EffectID? = nil, adding template: Effect.Kind.Template? = nil) {
        guard effectSession == nil else { return }
        finishSourceEdit()
        let selected = selectedElements
        var members = selected.count == 1 ? selected : selectedTopLevel
        members = members.filter { element in
            guard let position = drawing.locate(element.id)?.position else { return false }
            return drawing.layers[position.layer].isEditable
        }
        guard let first = members.first else { return }
        let existing = members.count == 1 ? first.effects : nil
        var stack = existing ?? EffectStack(frame: members.count == 1 ? Self.effectFrame(for: first) : .identity)
        var id = effect ?? (template == nil ? stack.effects.last?.id : nil)
        var adds = false
        if id == nil || !stack.effects.contains(where: { $0.id == id }) {
            guard stack.effects.count < EffectStack.maximumEffects else { return }
            let probe = members.count == 1 ? first : Element(content: .group(members))
            let box = geometry.effectBox(of: probe, frame: stack.frame)
            let starting = Effect.Kind.starting(template ?? .warp, for: box)
            // Picking the tool alone changes nothing yet.
            let added = Effect(template == nil ? starting.atRest : starting)
            stack.effects.append(added)
            id = added.id
            adds = template != nil
        }
        guard let id else { return }
        effectSession = EffectSession(members: members.map(\.id), stack: stack, effect: id, touched: adds, initial: existing)
        refreshEffectPreview()
    }

    /// Text and pictures are distorted along their own tilt.
    static func effectFrame(for element: Element) -> Transform {
        let own: Transform
        switch element.content {
        case .text(let box, _): own = box.transform
        case .image(_, let transform): own = transform
        default: return .identity
        }
        let direction = own.applyVector(Vec2(1, 0))
        guard direction.lengthSquared > 0, abs(direction.angle) > 1e-9 else { return .identity }
        return .rotation(direction.angle)
    }

    /// Keeps what was set up. Leaving the tool or doing something else ends a
    /// session this way too.
    public func finishEffectSession() {
        guard let session = effectSession else { return }
        cancelGesture()
        let members = session.members.compactMap { drawing.find($0) }
        effectSession = nil
        let stale = previewBounds()
        preview = Preview()
        var stack = session.stack
        // An effect that was never given a shape is not worth keeping.
        stack.effects.removeAll { effect in
            effect.id == session.effect && effect.kind.isIdentity
                && session.initial?.effects.contains { $0.id == effect.id } != true
        }
        let result = stack.effects.isEmpty ? nil : stack
        var change = ChangeSet()
        change.dirty = stale
        change.selectionChanged = true
        change.toolStateChanged = true
        guard session.touched, result != session.initial, !members.isEmpty else {
            notify(change)
            return
        }
        edit(session.initial == nil ? "Add Effect" : "Change Effect") {
            if members.count == 1 {
                drawing.modify(members[0].id) { $0.effects = result }
            } else if let id = collapse(members, into: Element(content: .group(members), effects: result)) {
                selection = Selection(elements: [id])
            }
        }
        notify(change)
    }

    public func cancelEffectSession() {
        guard effectSession != nil else { return }
        effectSession?.touched = false
        finishEffectSession()
    }

    /// Ends the session from its bar or the keyboard, and leaves the tool.
    public func closeEffectSession(apply: Bool) {
        if apply { finishEffectSession() } else { cancelEffectSession() }
        if tool == .warp { tool = .select }
        publishToolState()
    }

    /// Drops a session whose objects are gone.
    func sanitizeEffectState() {
        if let session = effectSession, session.members.contains(where: { drawing.find($0) == nil }) {
            effectSession = nil
            preview = Preview()
        }
        if let id = sourceEdit, drawing.find(id)?.effects == nil {
            sourceEdit = nil
            boundsCache.removeAll()
        }
    }

    // MARK: Settings

    public func setEffect(_ kind: Effect.Kind) {
        guard var session = effectSession, session.kind != kind else { return }
        cancelGesture()
        session.setKind(kind)
        session.touched = true
        effectSession = session
        refreshEffectPreview()
    }

    /// Swaps the effect for another kind, with settings that suit the object.
    public func setEffect(_ template: Effect.Kind.Template) {
        guard effectSession != nil else { return }
        setEffect(.starting(template, for: effectSessionBox))
    }

    /// Shows how a setting would look without choosing it. Nil goes back.
    public func previewEffect(_ kind: Effect.Kind?) {
        guard gesture == nil, var session = effectSession else { return }
        if let kind { session.setKind(kind) }
        showEffectPreview(session)
    }

    public func setDistortStroke(_ distorts: Bool) {
        guard effectSession != nil else { return }
        cancelGesture()
        effectSession?.stack.distortStroke = distorts
        effectSession?.touched = true
        refreshEffectPreview()
    }

    /// Turns a preset into a mesh that can be pulled about by hand.
    public func convertToMesh(columns: Int = 3, rows: Int = 3) {
        guard case .warp(let warp) = effectSession?.kind, let box = effectSessionBox else { return }
        setEffect(.envelope(Envelope(warp, size: box.size, columns: columns, rows: rows)))
    }

    public func setMesh(columns: Int, rows: Int) {
        guard case .envelope(let mesh) = effectSession?.kind else { return }
        setEffect(.envelope(mesh.resampled(columns: columns, rows: rows)))
    }

    func resetEffect(_ handle: EffectHandle) {
        guard let kind = effectSession?.kind else { return }
        switch (kind, handle) {
        case (.warp(var warp), .bend):
            warp.bend = 0
            setEffect(.warp(warp))
        case (.warp(var warp), .taperHorizontal):
            warp.horizontal = 0
            setEffect(.warp(warp))
        case (.warp(var warp), .taperVertical):
            warp.vertical = 0
            setEffect(.warp(warp))
        case (.envelope(var mesh), .node(let i)) where mesh.points.indices.contains(i):
            mesh.points[i] = mesh.restPoint(i)
            setEffect(.envelope(mesh))
        case (.envelope, .patch):
            break
        default:
            setEffect(kind.atRest)
        }
    }

    // MARK: Preview

    /// The object as the session has it.
    func element(of session: EffectSession) -> Element? {
        let members = session.members.compactMap { drawing.find($0) }
        guard let last = members.last else { return nil }
        var result = members.count == 1 ? last : Element(id: last.id, content: .group(members))
        result.effects = session.stack
        return result
    }

    /// The box the session's effects work on, in the space of their frame.
    public var effectSessionBox: Rect? {
        effectSession.flatMap(element(of:)).flatMap { geometry.effectBox(of: $0) }
    }

    func effectPreview(_ session: EffectSession) -> Preview {
        var result = Preview()
        guard let element = element(of: session) else { return result }
        if session.members.count == 1 {
            guard let topID = drawing.topLevelID(of: element.id), var top = drawing.element(topID) else { return result }
            top.modify(element.id) { $0 = element }
            result.replacements[topID] = top
            return result
        }
        // The front object stands in for all of them.
        for id in session.members { result.replacements[id] = Element(id: id, content: .group([])) }
        result.replacements[element.id] = element
        return grounded(result)
    }

    /// Keeps the canvas in step with the session.
    func refreshEffectPreview() {
        guard let session = effectSession else { return }
        showEffectPreview(session)
    }

    private func showEffectPreview(_ session: EffectSession) {
        let stale = previewBounds()
        preview = effectPreview(session)
        var change = ChangeSet()
        change.dirty = Rect.union(stale, previewBounds())
        change.selectionChanged = true
        change.toolStateChanged = true
        notify(change)
    }

    // MARK: Cage

    private struct Cage {
        var element: Element
        var kind: Effect.Kind
        var box: Rect
        var space: EffectSpace
        var frame: Transform
        /// Units of the frame's space for one screen point.
        var point: Double
        /// The effect being edited and those after it.
        var field: (any PointField)?

        /// Where a place in the resting box ends up in the document.
        func place(_ local: Vec2) -> Vec2 {
            let p = frame.apply(local)
            return field?.map(p) ?? p
        }

        /// The dots in the corners start a little inside and never meet.
        var dotInset: Double { min(14 * point, min(space.half.x, space.half.y) * 0.3) }
        var dotTravel: Double { min(space.half.x, space.half.y) - 2 * dotInset }

        /// How far the bend handle travels for a full bend.
        func reach(_ axis: WarpAxis) -> Double {
            max(axis == .horizontal ? space.half.y : space.half.x, 40 * point)
        }
    }

    private func cage(_ session: EffectSession) -> Cage? {
        guard let element = element(of: session), let kind = session.kind,
              let box = geometry.effectBox(of: element) else { return nil }
        let scale = abs(session.stack.frame.determinant).squareRoot()
        guard scale > 0 else { return nil }
        return Cage(element: element, kind: kind, box: box, space: EffectSpace(box), frame: session.stack.frame,
                    point: 1 / (viewScale * scale), field: geometry.effectField(of: element, from: session.effect))
    }

    /// The grips of the session, and the point each one is tied to if it
    /// stands apart from the cage.
    func effectHandles() -> [(handle: EffectHandle, point: Vec2, tie: Vec2?)] {
        effectSession.flatMap(cage).map(handles) ?? []
    }

    private func handles(_ cage: Cage) -> [(handle: EffectHandle, point: Vec2, tie: Vec2?)] {
        let c = cage.space.center
        let half = cage.space.half
        let frame = cage.frame
        let gap = 22 * cage.point
        switch cage.kind {
        case .warp(let warp):
            let across = warp.axis == .horizontal
            let edge = across ? Vec2(c.x, c.y - half.y) : Vec2(c.x - half.x, c.y)
            // Clear of the object, which may be small.
            let travel = gap + warp.bend * cage.reach(warp.axis)
            let bend = edge - (across ? Vec2(0, travel) : Vec2(travel, 0))
            // Beside the bent sides, whatever the tapers do to those.
            var level = warp
            level.horizontal = 0
            level.vertical = 0
            let field = WarpField(level, box: cage.box)
            let side = field.map(Vec2(c.x + half.x, c.y)) + Vec2(gap, -warp.horizontal * half.y)
            let foot = field.map(Vec2(c.x, c.y + half.y)) + Vec2(warp.vertical * half.x, gap)
            return [
                (.bend, frame.apply(bend), cage.place(edge)),
                (.taperHorizontal, frame.apply(side), nil),
                (.taperVertical, frame.apply(foot), nil),
            ]
        case .envelope(let mesh):
            // The mesh itself is what `place` would apply, so only what comes
            // after it is left to do.
            return mesh.points.indices.map { i in
                (.node(i), cage.place(cage.space.point(unit: mesh.restPoint(i))), nil)
            }
        case .twirl(let angle):
            let center = frame.apply(c)
            return [(.twirl, frame.apply(c + .polar(radius: 56 * cage.point, angle: angle - .pi / 2)), center)]
        case .puckerBloat(let amount):
            let corner = Vec2(half.x, -half.y)
            return [(.bloat, frame.apply(c + corner * (0.5 + amount * 0.4)), frame.apply(c))]
        case .roundCorners(let radius):
            let inset = cage.dotInset + min(1, radius / min(half.x, half.y)) * cage.dotTravel
            return Rect(c - half, c + half).corners.enumerated().map { i, corner in
                let inward = Vec2(corner.x < c.x ? inset : -inset, corner.y < c.y ? inset : -inset)
                return (.corner(i), frame.apply(corner + inward), nil)
            }
        case .zigzag(let amplitude, _, _):
            guard let edge = geometry.firstEdge(of: cage.element) else { return [] }
            return [(.amplitude, frame.apply(edge.point + edge.normal * amplitude), frame.apply(edge.point))]
        case .offset(let distance, _):
            return [(.distance, frame.apply(Vec2(c.x + half.x + distance, c.y)), frame.apply(Vec2(c.x + half.x, c.y)))]
        case .roughen, .tweak:
            return []
        }
    }

    func pickEffectHandle(at point: Vec2) -> EffectHandle? {
        guard let session = effectSession, let cage = cage(session) else { return nil }
        let reach = Self.nodeTolerance / viewScale
        let hit = handles(cage)
            .map { (handle: $0.handle, distance: $0.point.distance(to: point)) }
            .filter { $0.distance <= reach }
            .min { $0.distance < $1.distance }
        if let hit { return hit.handle }
        // Between the points of a mesh, the ones around the finger give way.
        guard case .envelope(let mesh) = cage.kind else { return nil }
        let outline = cageLines(cage)
        guard let border = outline.first, border.contains(point) else { return nil }
        let places = mesh.points.indices.map { cage.place(cage.space.point(unit: mesh.restPoint($0))) }
        let nearest = places.indices.sorted { places[$0].distance(to: point) < places[$1].distance(to: point) }.prefix(4)
        var sum = Vec2.zero
        var total = 0.0
        for i in nearest {
            let weight = 1 / max(1e-9, places[i].distance(to: point))
            sum += mesh.restPoint(i) * weight
            total += weight
        }
        return .patch(sum / total)
    }

    /// The box as the effect bends it, then the lines of a mesh.
    private func cageLines(_ cage: Cage) -> [PathData] {
        let low = cage.space.center - cage.space.half
        let size = cage.space.half * 2
        func at(_ x: Double, _ y: Double) -> Vec2 { cage.frame.apply(Vec2(low.x + x * size.x, low.y + y * size.y)) }
        var lines = [PathData(points: [at(0, 0), at(1, 0), at(1, 1), at(0, 1)], closed: true)]
        if case .envelope(let mesh) = cage.kind {
            for c in 1..<max(2, mesh.columns) where mesh.columns > 1 {
                let x = Double(c) / Double(mesh.columns)
                lines.append(PathData(points: [at(x, 0), at(x, 1)]))
            }
            for r in 1..<max(2, mesh.rows) where mesh.rows > 1 {
                let y = Double(r) / Double(mesh.rows)
                lines.append(PathData(points: [at(0, y), at(1, y)]))
            }
        }
        guard let field = cage.field else { return lines }
        var resampler = PathResampler(tolerance: 0.5 / viewScale, maximumDepth: 5)
        return lines.map { resampler.deform($0, by: field) }
    }

    func appendEffectCage(to result: inout [OverlayPrimitive]) {
        guard let session = effectSession, let cage = cage(session) else { return }
        let accent = InkColor(red: 0.176, green: 0.373, blue: 0.937)
        for (i, line) in cageLines(cage).enumerated() {
            result.append(.outline(line, i == 0 ? accent : accent.withAlpha(0.45)))
        }
        for item in handles(cage) {
            if let tie = item.tie { result.append(.gradientAxis(tie, item.point)) }
            switch item.handle {
            case .bend, .twirl, .bloat, .amplitude, .distance: result.append(.puck(item.point))
            case .node, .corner: result.append(.grip(item.point))
            default: result.append(.knob(item.point))
            }
        }
        if case .effect(let handle, _) = gesture?.kind, gesture?.moved == true,
           let point = handles(cage).first(where: { $0.handle == handle })?.point,
           let text = Self.label(cage.kind, handle) {
            result.append(.label(point, handle, text))
        }
    }

    /// Grips with one value, for those who cannot drag them.
    public var effectControls: [(handle: EffectHandle, point: Vec2, value: String)] {
        guard let kind = effectSession?.kind else { return [] }
        return effectHandles().compactMap { item in
            // All four corners share one value.
            if case .corner(let i) = item.handle, i > 0 { return nil }
            return Self.label(kind, item.handle).map { (item.handle, item.point, $0) }
        }
    }

    /// Changes the value of a grip by a few steps.
    public func adjustEffect(_ handle: EffectHandle, by steps: Int) {
        guard let kind = effectSession?.kind else { return }
        let part = Double(steps) * 0.05
        func unit(_ v: Double) -> Double { min(1, max(-1, ((v + part) * 100).rounded() / 100)) }
        let length = (effectSessionBox.map { min($0.width, $0.height) } ?? 100) * part / 2
        switch kind {
        case .warp(var warp):
            switch handle {
            case .bend: warp.bend = unit(warp.bend)
            case .taperHorizontal: warp.horizontal = unit(warp.horizontal)
            case .taperVertical: warp.vertical = unit(warp.vertical)
            default: return
            }
            setEffect(.warp(warp))
        case .twirl(let angle): setEffect(.twirl(angle: angle + Double(steps) * .pi / 36))
        case .puckerBloat(let amount): setEffect(.puckerBloat(amount: unit(amount)))
        case .roundCorners(let radius): setEffect(.roundCorners(radius: max(0, radius + length)))
        case .zigzag(let amplitude, let ridges, let smooth):
            setEffect(.zigzag(amplitude: amplitude + length, ridges: ridges, smooth: smooth))
        case .offset(let distance, let join): setEffect(.offset(distance: distance + length, join: join))
        case .envelope, .roughen, .tweak: break
        }
    }

    /// The value shown while a grip is dragged.
    static func label(_ kind: Effect.Kind, _ handle: EffectHandle) -> String? {
        func percent(_ v: Double) -> String { "\(Int((v * 100).rounded()))%" }
        func length(_ v: Double) -> String { v.formatted(.number.precision(.fractionLength(0...1))) }
        return switch (kind, handle) {
        case (.warp(let warp), .bend): percent(warp.bend)
        case (.warp(let warp), .taperHorizontal): percent(warp.horizontal)
        case (.warp(let warp), .taperVertical): percent(warp.vertical)
        case (.twirl(let angle), _): "\(Int((angle * 180 / .pi).rounded()))°"
        case (.puckerBloat(let amount), _): percent(amount)
        case (.roundCorners(let radius), _): length(radius)
        case (.zigzag(let amplitude, _, _), _): length(amplitude)
        case (.offset(let distance, _), _): length(distance)
        default: nil
        }
    }

    /// The settings a drag of `handle` gives, starting from `original`.
    func effectKind(dragging handle: EffectHandle, from original: EffectStack, start: Vec2, to point: Vec2,
                    constrain: Bool) -> Effect.Kind? {
        guard var session = effectSession, let inverse = original.frame.inverted() else { return nil }
        let currentKind = session.kind
        session.stack = original
        guard let cage = cage(session) else { return nil }
        var delta = inverse.applyVector(point - start)
        let half = cage.space.half
        /// Settles on nothing when close to it.
        func unit(_ v: Double) -> Double { abs(v) < 0.03 ? 0 : min(1, max(-1, v)) }
        func length(_ v: Double) -> Double { abs(v) < 4 * cage.point ? 0 : v }

        switch cage.kind {
        case .warp(var warp):
            switch handle {
            case .bend:
                let travel = warp.axis == .horizontal ? -delta.y : -delta.x
                warp.bend = unit(warp.bend + travel / cage.reach(warp.axis))
            case .taperHorizontal: warp.horizontal = unit(warp.horizontal - delta.y / half.y)
            case .taperVertical: warp.vertical = unit(warp.vertical + delta.x / half.x)
            default: return nil
            }
            return .warp(warp)
        case .envelope(var mesh):
            if constrain { delta = abs(delta.x) > abs(delta.y) ? Vec2(delta.x, 0) : Vec2(0, delta.y) }
            let step = Vec2(delta.x / (half.x * 2), delta.y / (half.y * 2))
            switch handle {
            case .node(let i) where mesh.points.indices.contains(i):
                mesh.points[i] += step
            case .patch(let place):
                func distance(_ i: Int) -> Double { mesh.restPoint(i).distance(to: place) }
                let nearest = mesh.points.indices.sorted { distance($0) < distance($1) }.prefix(4)
                let least = max(1e-6, nearest.first.map(distance) ?? 0)
                for i in nearest { mesh.points[i] += step * min(1, least / max(1e-6, distance(i))) }
            default: return nil
            }
            return .envelope(mesh)
        case .twirl(let angle):
            let center = cage.space.center
            var turned = angle + (inverse.apply(point) - center).angle - (inverse.apply(start) - center).angle
            // Going round more than once keeps counting.
            if case .twirl(let current) = currentKind {
                turned += ((current - turned) / (2 * .pi)).rounded() * 2 * .pi
            }
            if constrain { turned = (turned / (.pi / 12)).rounded() * (.pi / 12) }
            return .twirl(angle: abs(turned) < 0.05 ? 0 : turned)
        case .puckerBloat(let amount):
            let ray = Vec2(half.x, -half.y)
            return .puckerBloat(amount: unit(amount + delta.dot(ray) / ray.lengthSquared / 0.4))
        case .roundCorners(let radius):
            guard case .corner(let i) = handle else { return nil }
            let inward = Vec2(i == 0 || i == 3 ? 1 : -1, i < 2 ? 1 : -1)
            let limit = min(half.x, half.y)
            return .roundCorners(radius: max(0, length(min(limit, min(radius, limit) + delta.dot(inward) / 2 * limit / cage.dotTravel))))
        case .zigzag(let amplitude, let ridges, let smooth):
            guard let edge = geometry.firstEdge(of: cage.element) else { return nil }
            return .zigzag(amplitude: length(amplitude + delta.dot(edge.normal)), ridges: ridges, smooth: smooth)
        case .offset(let distance, let join):
            return .offset(distance: length(distance + delta.x), join: join)
        case .roughen, .tweak:
            return nil
        }
    }

    /// Moves the session to another object.
    func tapEffect(_ event: PointerEvent) {
        guard let pick = pickElement(at: event.location) else { return }
        if let session = effectSession, session.members.contains(where: { $0 == pick.element || $0 == pick.leaf }) { return }
        finishEffectSession()
        select([pick.element])
        beginEffectSession()
    }
}
