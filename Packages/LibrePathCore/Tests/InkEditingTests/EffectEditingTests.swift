import Foundation
@testable import InkEditing
import InkGeometry
import InkModel
import Testing

@MainActor @Suite struct EffectEditingTests {
    private func selected(_ make: (Editor) -> ElementID = { $0.rectangle(100, 100, 200, 100) }) -> (Editor, ElementID) {
        let editor = makeEditor()
        let id = make(editor)
        editor.select([id])
        return (editor, id)
    }

    private func warped(_ warp: Warp = Warp(.arc, bend: 0.5)) -> (Editor, ElementID) {
        let (editor, id) = selected()
        editor.tool = .warp
        editor.setEffect(.warp(warp))
        editor.closeEffectSession(apply: true)
        return (editor, id)
    }

    private func handle(_ editor: Editor, _ handle: EffectHandle) throws -> Vec2 {
        try #require(editor.effectHandles().first { $0.handle == handle }?.point)
    }

    @Test func pickingTheToolChangesNothing() {
        let (editor, id) = selected()
        let before = editor.drawing
        editor.tool = .warp
        #expect(editor.effectSession?.kind?.template == .warp)
        editor.tool = .select
        #expect(editor.drawing == before)
        #expect(editor.drawing.find(id)?.effects == nil)
    }

    @Test func aSessionIsOneStepToUndo() throws {
        let (editor, id) = selected()
        let before = editor.drawing
        editor.tool = .warp
        let bend = try handle(editor, .bend)
        editor.drag(bend, bend + Vec2(0, -20))
        editor.setEffect(.warp(Warp(.flag, bend: 0.3)))
        #expect(editor.drawing == before)
        editor.closeEffectSession(apply: true)
        #expect(editor.tool == .select)
        #expect(editor.drawing.find(id)?.effects?.effects.map(\.kind) == [.warp(Warp(.flag, bend: 0.3))])
        editor.undo()
        #expect(editor.drawing == before)
    }

    @Test func undoWhileSettingUpStartsOver() {
        let (editor, _) = selected()
        let before = editor.drawing
        editor.tool = .warp
        editor.setEffect(.warp(Warp(.flag, bend: 0.3)))
        editor.undo()
        #expect(editor.drawing == before)
        #expect(editor.effectSession?.touched == false)
    }

    @Test func cancellingPutsTheEffectBack() {
        let (editor, id) = warped()
        let before = editor.drawing.find(id)
        editor.tool = .warp
        editor.setEffect(.warp(Warp(.wave, bend: -1)))
        editor.closeEffectSession(apply: false)
        #expect(editor.drawing.find(id) == before)
        #expect(editor.preview.isEmpty)
    }

    @Test func handlesSetTheWarp() throws {
        let (editor, _) = selected()
        editor.tool = .warp
        let bend = try handle(editor, .bend)
        editor.drag(bend, bend + Vec2(0, -25))
        guard case .warp(let up) = editor.effectSession?.kind else { Issue.record("no warp"); return }
        #expect(up.bend > 0.4)
        let taper = try handle(editor, .taperVertical)
        editor.drag(taper, taper + Vec2(50, 0))
        guard case .warp(let tapered) = editor.effectSession?.kind else { return }
        #expect(abs(tapered.vertical - 0.5) < 1e-6)
        #expect(tapered.bend == up.bend)
        // Close to nothing is nothing.
        let back = try handle(editor, .taperVertical)
        editor.drag(back, back + Vec2(-49, 0))
        guard case .warp(let level) = editor.effectSession?.kind else { return }
        #expect(level.vertical == 0)
        editor.tap(try handle(editor, .bend), count: 2)
        guard case .warp(let reset) = editor.effectSession?.kind else { return }
        #expect(reset.bend == 0)
    }

    @Test func cancellingADragPutsTheSettingBack() throws {
        let (editor, _) = selected()
        editor.tool = .warp
        editor.setEffect(.warp(Warp(.arc, bend: 0.5)))
        let bend = try handle(editor, .bend)
        editor.pointer(.began, PointerEvent(bend))
        editor.pointer(.moved, PointerEvent(bend + Vec2(0, 60)))
        editor.pointer(.cancelled, PointerEvent(bend))
        #expect(editor.effectSession?.kind == .warp(Warp(.arc, bend: 0.5)))
    }

    @Test(arguments: Effect.Kind.Template.allCases)
    func everyHandleFollowsTheFinger(template: Effect.Kind.Template) throws {
        let (editor, _) = selected()
        editor.addEffect(template)
        #expect(editor.effectSession?.kind?.template == template)
        for item in editor.effectHandles() {
            let start = try handle(editor, item.handle)
            let before = editor.effectSession?.kind
            let step = switch item.handle {
            case .corner(let i): Vec2(i == 0 || i == 3 ? 4 : -4, i < 2 ? 4 : -4)
            case .taperVertical, .twirl, .distance: Vec2(9, 0)
            case .bloat: Vec2(16, -8)
            default: Vec2(0, 9)
            }
            editor.drag(start, start + step)
            #expect(editor.effectSession?.kind != before, "\(item.handle)")
            let end = try handle(editor, item.handle)
            // A knob stays on its circle.
            #expect(end.distance(to: start + step) < (item.handle == .twirl ? 9 : 4), "\(item.handle)")
        }
    }

    @Test func aPresetBecomesAMeshOfTheSameShape() throws {
        let (editor, id) = warped()
        let before = editor.bounds(id)
        editor.tool = .warp
        editor.convertToMesh()
        let after = try #require(editor.effectSessionBox)
        #expect(after.width == 200)
        editor.closeEffectSession(apply: true)
        let mesh = editor.bounds(id)
        #expect(abs(mesh.minY - before.minY) < 3 && abs(mesh.maxX - before.maxX) < 3)
    }

    @Test func pullingBetweenMeshPointsMovesSeveral() {
        let (editor, _) = selected()
        editor.tool = .warp
        editor.convertToMesh()
        let rest = Envelope(columns: 3, rows: 3)
        editor.drag(Vec2(200, 150), Vec2(200, 165))
        guard case .envelope(let mesh) = editor.effectSession?.kind else { Issue.record("no mesh"); return }
        #expect(zip(mesh.points, rest.points).count { $0.distance(to: $1) > 1e-6 } == 4)
    }

    @Test func severalObjectsShareOneCage() {
        let editor = makeEditor()
        let a = editor.rectangle(50, 50, 50, 50)
        let b = editor.rectangle(200, 50, 50, 50)
        editor.select([a, b])
        editor.tool = .warp
        #expect(editor.effectSessionBox?.width == 200)
        editor.setEffect(.warp(Warp(.arch, bend: 0.5)))
        editor.closeEffectSession(apply: true)
        #expect(editor.elements.count == 1)
        #expect(editor.elements[0].isGroup && editor.elements[0].effects != nil)
        editor.undo()
        #expect(editor.elements.count == 2)
    }

    @Test func whatShowsIsWhatIsPicked() {
        let (editor, id) = warped(Warp(.arc, bend: 1))
        let outline = editor.geometry.resolved(editor.drawing.find(id)!).contours
        let inside = [Vec2(103, 103), Vec2(103, 197), Vec2(200, 103), Vec2(200, 197)]
            .map { PathData.contains($0, paths: outline, fillRule: .nonZero) }
        // Parts of the old area are empty now.
        #expect(inside.contains(false))
        for (point, inside) in zip([Vec2(103, 103), Vec2(103, 197), Vec2(200, 103), Vec2(200, 197)], inside) where inside {
            #expect(editor.pickElement(at: point)?.element == id)
        }
        let bounds = editor.bounds(id)
        #expect(editor.pickElement(at: Vec2(bounds.midX, bounds.minY + 3))?.element == id)
        #expect(editor.pickElement(at: Vec2(bounds.minX + 1, bounds.minY + 1)) == nil)
    }

    @Test func anchorsFollowTheFingerThroughAWarp() throws {
        let (editor, id) = warped(Warp(.bulge, bend: 0.5))
        editor.tool = .directSelect
        let shown = try #require(editor.placedLeaves(of: id).first)
        let source = try #require(shown.leaf.path?.nodes[0])
        let anchor = try #require(shown.placement.place(source)?.anchor)
        editor.tap(anchor)
        #expect(editor.selection.nodes.count == 1)
        let target = anchor + Vec2(-4, -3)
        editor.drag(anchor, target)
        let moved = try #require(editor.placedLeaves(of: id).first)
        let index = try #require(editor.selection.nodes.first?.node)
        let place = try #require(moved.placement.place(moved.leaf.path!.nodes[index])?.anchor)
        #expect(place.distance(to: target) < 2.5)
        #expect(editor.drawing.find(id)?.effects != nil)
    }

    @Test func doubleTapOpensTheSource() {
        let (editor, id) = warped()
        editor.tap(Vec2(200, 130), count: 2)
        #expect(editor.sourceEdit == id)
        #expect(editor.tool == .directSelect)
        #expect(editor.placement(of: id).place(BezierNode(Vec2(100, 100)))?.anchor == Vec2(100, 100))
        editor.finishSourceEdit()
        #expect(editor.sourceEdit == nil)
        #expect(editor.drawing.find(id)?.effects != nil)
    }

    @Test func commandsMoveEffectsAbout() throws {
        let (editor, a) = warped()
        let b = editor.rectangle(20, 300, 60, 40)
        editor.select([a])
        editor.perform(.copyEffects)
        editor.select([b])
        editor.perform(.pasteEffects)
        #expect(editor.drawing.find(b)?.effects?.effects.map(\.kind) == editor.drawing.find(a)?.effects?.effects.map(\.kind))
        #expect(editor.drawing.find(b)?.effects?.effects[0].id != editor.drawing.find(a)?.effects?.effects[0].id)
        editor.perform(.clearEffects)
        #expect(editor.drawing.find(b)?.effects == nil)

        editor.select([a])
        let before = editor.bounds(a)
        editor.perform(.expandEffects)
        let written = try #require(editor.selection.elements.first)
        #expect(editor.drawing.find(written)?.effects == nil)
        #expect(abs(editor.bounds(written).height - before.height) < 0.5)
    }

    @Test func theStackCanBeEdited() {
        let (editor, id) = warped()
        editor.addEffect(.twirl)
        editor.closeEffectSession(apply: true)
        func stack() -> [Effect] { editor.drawing.find(id)?.effects?.effects ?? [] }
        #expect(stack().map(\.kind.template) == [.warp, .twirl])
        editor.moveEffect(from: 1, to: 0)
        #expect(stack().map(\.kind.template) == [.twirl, .warp])
        editor.setEffect(stack()[0].id, enabled: false)
        #expect(stack().map(\.enabled) == [false, true])
        editor.adjustEffect(stack()[1].id)
        #expect(editor.effectSession?.effect == stack()[1].id)
        editor.closeEffectSession(apply: true)
        editor.removeEffect(stack()[0].id)
        editor.removeEffect(stack()[0].id)
        #expect(editor.drawing.find(id)?.effects == nil)
    }

    @Test func deletingTheObjectEndsTheSession() {
        let (editor, id) = selected()
        editor.tool = .warp
        editor.setEffect(.warp(Warp(.flag, bend: 0.3)))
        editor.perform(.delete)
        #expect(editor.drawing.find(id) == nil)
        #expect(editor.effectSession == nil)
        #expect(editor.preview.isEmpty)
    }

    @Test func bentPicturesGetNumbersOfTheirOwn() {
        let editor = makeEditor()
        editor.placeImage(ImageAsset(data: Data([0]), pixelSize: Size2(200, 100), mimeType: "image/png"), at: Vec2(200, 200))
        editor.addEffect(.warp)
        editor.setEffect(.warp(Warp(.flag, bend: 0.5)))
        editor.closeEffectSession(apply: true)
        editor.perform(.expandEffects)
        var seen: Set<ElementID> = []
        var count = 0
        for element in editor.elements { element.forEachDescendant { seen.insert($0.id); count += 1 } }
        #expect(count > 4)
        #expect(seen.count == count)
    }
}
