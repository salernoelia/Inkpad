import Foundation
import InkEditing
import InkGeometry
import InkModel
import Testing

@MainActor @Suite struct ReplicaPatternTests {
    private func selectedRectangle() -> (Editor, ElementID) {
        let editor = makeEditor()
        let id = editor.rectangle(40, 40, 40, 40)
        editor.select([id])
        return (editor, id)
    }

    @Test func mirrorAppliesAsOneLiveReplica() {
        let (editor, _) = selectedRectangle()
        editor.tool = .mirror
        #expect(editor.replicaSession?.replicator.transforms.count == 2)
        editor.setReplicaLive(true)
        editor.finishReplicaSession(apply: true)
        #expect(editor.elements.first?.replicator?.mirrorMode == .mirror)
        editor.undoManager.undo()
        #expect(editor.elements.first?.replicator == nil)
    }

    @Test func leavingAnUntouchedMirrorChangesNothing() {
        let (editor, id) = selectedRectangle()
        editor.tool = .mirror
        editor.tool = .select
        #expect(editor.drawing.find(id)?.replicator == nil)
        #expect(editor.elements.count == 1)
    }

    @Test func applyingWritesOrdinaryPaths() {
        let (editor, _) = selectedRectangle()
        editor.tool = .mirror
        editor.finishReplicaSession(apply: true)
        #expect(editor.elements.count == 2)
        #expect(editor.elements.allSatisfy { $0.replicator == nil && $0.path != nil })
        #expect(editor.selection.elements == Set(editor.elements.map(\.id)))
    }

    @Test func applyingALinkedMirrorWritesItsPaths() {
        let (editor, _) = selectedRectangle()
        editor.tool = .mirror
        editor.setReplicaLive(true)
        editor.finishReplicaSession(apply: true)
        editor.tool = .select
        editor.tool = .mirror
        #expect(editor.replicaSession?.existing != nil)
        editor.finishReplicaSession(apply: true)
        #expect(editor.elements.count == 2)
        #expect(editor.elements.allSatisfy { $0.replicator == nil && $0.path != nil })
    }

    private func linkedMirror() -> Editor {
        let (editor, _) = selectedRectangle()
        editor.tool = .mirror
        editor.setReplicaLive(true)
        editor.finishReplicaSession(apply: true)
        editor.tool = .select
        return editor
    }

    @Test func applyingEffectsBakesALinkedMirror() {
        let editor = linkedMirror()
        #expect(editor.canPerform(.expandEffects))
        editor.applyEffects()
        let baked = editor.elements.first
        #expect(editor.elements.count == 1)
        #expect(baked?.replicator == nil)
        #expect(baked?.children?.count == 2)
        #expect(editor.selection.elements == Set([baked?.id].compactMap { $0 }))
        #expect(!editor.canPerform(.expandEffects))
        editor.undoManager.undo()
        #expect(editor.elements.first?.replicator != nil)
    }

    @Test func applyingEffectsBakesWhatIsSetOnTheMirrorToo() {
        let editor = linkedMirror()
        editor.addEffect(.roughen)
        editor.applyEffects()
        #expect(editor.elements.first?.replicator == nil)
        #expect(editor.elements.first?.effects == nil)
        #expect(editor.elements.first?.children?.count == 2)
    }

    @Test func applyingEffectsWhileTheMirrorIsBeingAdjustedBakesIt() {
        let editor = linkedMirror()
        editor.tool = .mirror
        editor.setMirrorMode(.kaleidoscope)
        editor.applyEffects()
        #expect(editor.replicaSession == nil)
        #expect(editor.elements.first?.replicator == nil)
        #expect((editor.elements.first?.children?.count ?? 0) > 2)
    }

    @Test func whatWasJustDrawnInTheGuideCanBeBaked() {
        for command in [Command.expandEffects, .flatten] {
            let editor = makeEditor()
            editor.tool = .mirror
            editor.finishReplicaSession()
            let id = editor.rectangle(40, 40, 40, 40)
            editor.select([id])
            #expect(editor.selectedReplicas.count == 1)
            editor.perform(command)
            #expect(editor.guide == nil)
            #expect(editor.elements.first?.replicator == nil)
            #expect(editor.elements.first?.children?.count == 2)
        }
    }

    @Test func cancellingPutsAnExistingMirrorBack() {
        let (editor, _) = selectedRectangle()
        editor.tool = .mirror
        editor.setReplicaLive(true)
        editor.finishReplicaSession(apply: true)
        editor.tool = .select
        editor.tool = .mirror
        let before = editor.elements.first?.replicator
        editor.setMirrorMode(.kaleidoscope)
        #expect(editor.elements.first?.replicator != before)
        editor.cancelReplicaSession()
        #expect(editor.elements.first?.replicator == before)
    }

    @Test func applyingTheGuideWritesWhatWasDrawn() {
        let editor = makeEditor()
        editor.tool = .mirror
        editor.finishReplicaSession()
        editor.rectangle(40, 40, 40, 40)
        editor.applyGuide()
        #expect(editor.guide == nil)
        #expect(editor.elements.count == 2)
        #expect(editor.elements.allSatisfy { $0.replicator == nil && $0.path != nil })
    }

    @Test func flattenWritesOrdinaryObjects() {
        let (editor, _) = selectedRectangle()
        editor.tool = .repeating
        editor.setReplicaLive(true)
        editor.finishReplicaSession(apply: true)
        editor.tool = .select
        editor.perform(.flatten)
        #expect(editor.elements.first?.replicator == nil)
        #expect(editor.elements.first?.children?.count == 3)
    }

    @Test func drawingInsideTheGuideIsMirrored() {
        let editor = makeEditor()
        editor.tool = .mirror
        editor.finishReplicaSession()
        editor.rectangle(40, 40, 40, 40)
        #expect(editor.drawing.layers[0].elements.count == 1)
        #expect(editor.drawing.layers[0].elements[0].replicator != nil)
        editor.exitGuide()
        editor.rectangle(100, 100, 40, 40)
        #expect(editor.drawing.layers[0].elements.count == 2)
    }

    @Test func madePatternFillsTheNextShapeAndFlattens() {
        let (editor, _) = selectedRectangle()
        editor.makePattern()
        #expect(editor.drawing.patterns.count == 1)
        let shape = editor.rectangle(100, 100, 200, 200)
        #expect(editor.drawing.find(shape)?.style?.fill?.pattern != nil)
        editor.select([shape])
        editor.tool = .select
        editor.perform(.flatten)
        let style = editor.elements.last?.style
        #expect(style?.fill == nil)
        #expect((style?.masked?.count ?? 0) >= 25)
        let ids = style?.masked?.map(\.id) ?? []
        #expect(Set(ids).count == ids.count)
    }

    @Test func pastedPatternBringsItsTile() {
        let (editor, _) = selectedRectangle()
        editor.makePattern()
        let shape = editor.rectangle(100, 100, 80, 80)
        editor.select([shape])
        let copied = editor.copySelection()!.elements
        let other = makeEditor()
        other.paste(copied, patterns: editor.patterns(usedBy: copied))
        #expect(other.drawing.patterns.count == 1)
    }

    @Test func editingATileUpdatesIt() {
        let (editor, _) = selectedRectangle()
        editor.makePattern()
        let shape = editor.rectangle(100, 100, 200, 200)
        editor.select([shape])
        editor.tool = .select
        editor.editTile()
        #expect(editor.tileEdit != nil)
        #expect(editor.drawing.layers.count == 2)
        #expect(editor.drawing.workingLayers.count == 1)
        #expect(editor.canvasBounds.size == editor.drawing.patterns.values.first?.size)
        let placed = editor.drawing.layers[1].elements[0]
        let bounds = editor.geometry.bounds(of: placed)!
        editor.rectangle(bounds.minX + 5, bounds.minY + 5, 10, 10)
        editor.finishTileEdit()
        #expect(editor.drawing.layers.count == 1)
        #expect(editor.drawing.patterns.values.first?.elements.count == 2)
    }

    @Test func joinWeldsAnOpenPathToItsMirrorImage() {
        let half = PathData(points: [Vec2(100, 40), Vec2(60, 80), Vec2(100, 160)], closed: false)
        let editor = makeEditor { $0.append(Element(content: .path(half, Style(stroke: LineStyle())))) }
        editor.select([editor.elements[0].id])
        editor.tool = .mirror
        var mirror = editor.replicaSession!.replicator
        mirror.layout = .symmetry(origin: Vec2(100, 100), angle: .pi / 2, order: 1, reflect: true)
        mirror.join = true
        editor.setReplicator(mirror)
        editor.setReplicaLive(true)
        editor.finishReplicaSession(apply: true)
        editor.tool = .select
        editor.perform(.flatten)
        let written = editor.elements.first?.children ?? []
        #expect(written.count == 1)
        #expect(written.first?.path?.closed == true)
    }
}
