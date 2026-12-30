@testable import InkEditing
import InkGeometry
import InkModel
import Testing

/// Short cuts taken while pointing and dragging, held against the long way round.
@MainActor @Suite struct InteractionFastPathTests {
    private static func square(_ x: Double, _ y: Double, _ side: Double = 10) -> Element {
        Element(content: .path(.rectangle(Rect(x: x, y: y, width: side, height: side)),
                               Style(fill: .color(.black))))
    }

    /// An editor holding one group, with the changes it publishes.
    private func grouped(_ members: [Element], _ configure: (inout Element) -> Void = { _ in }) -> Editor {
        var group = Element(content: .group(members))
        configure(&group)
        return makeEditor { $0.append(group) }
    }

    /// The members as the drawing has them, which gave them names of its own.
    private func members(_ editor: Editor) -> [Element] { editor.drawing.layers[0].elements[0].children ?? [] }

    private func dirty(_ editor: Editor, _ body: () -> Void) -> Rect? {
        var result: Rect?
        editor.onChange = { if $0.documentChanged { result = $0.dirty } }
        body()
        return result
    }

    @Test func aChangeInsideAGroupRepaintsOnlyWhatChanged() throws {
        let editor = grouped([Self.square(10, 10), Self.square(300, 300)])
        editor.select([members(editor)[0].id])
        let area = try #require(dirty(editor) { editor.perform(.nudge(Vec2(1, 0))) })
        #expect(area == Rect(x: 10, y: 10, width: 11, height: 10))
        let back = try #require(dirty(editor) { editor.undo() })
        #expect(back == area)
    }

    /// While it is dragged the whole group is taken out of the picture.
    @Test func aGroupThatWasPreviewedIsRepaintedWhole() throws {
        let editor = grouped([Self.square(10, 10), Self.square(300, 300)])
        editor.select([members(editor)[0].id])
        let area = try #require(dirty(editor) { editor.drag(Vec2(15, 15), Vec2(45, 15)) })
        #expect(area.contains(Rect(x: 300, y: 300, width: 10, height: 10)))
    }

    @Test func aGroupThatCastsAShadowIsRepaintedWhole() throws {
        let editor = grouped([Self.square(10, 10), Self.square(300, 300)]) { $0.shadow = DropShadow() }
        editor.select([members(editor)[0].id])
        let area = try #require(dirty(editor) { editor.perform(.nudge(Vec2(1, 0))) })
        #expect(area.contains(Rect(x: 10, y: 10, width: 300, height: 300)))
    }

    @Test func membersThatChangePlacesAreRepainted() throws {
        let editor = grouped([Self.square(10, 10), Self.square(15, 10), Self.square(300, 300)])
        let parts = members(editor)
        let area = try #require(dirty(editor) {
            editor.edit("Reorder") {
                editor.drawing.modify(editor.drawing.layers[0].elements[0].id) {
                    $0.setChildren([parts[1], parts[0], parts[2]])
                }
            }
        })
        #expect(area.contains(Rect(x: 10, y: 10, width: 10, height: 10)))
        #expect(area.maxX < 300)
    }

    @Test func theSelectionBoundsFollowEveryChange() {
        let editor = makeEditor()
        editor.rectangle(10, 10, 50, 50)
        editor.perform(.selectAll)
        let before = editor.selectionBounds
        editor.perform(.nudge(Vec2(5, 0)))
        #expect(editor.selectionBounds == before?.offsetBy(Vec2(5, 0)))
        editor.undo()
        #expect(editor.selectionBounds == before)
    }

    /// The lines an overlay shows, where they end up.
    private func lines(_ editor: Editor) -> [PathData] {
        editor.overlay().flatMap { primitive -> [PathData] in
            guard case .outlines(let contours, _, let moved) = primitive else { return [] }
            return moved.map { t in contours.map { $0.transformed(t) } } ?? contours
        }
    }

    private func movements(_ editor: Editor) -> [Transform] {
        editor.overlay().compactMap { if case .outlines(_, _, let moved) = $0 { moved } else { nil } }
    }

    @Test(arguments: [ToolKind.select, .rotate, .scale])
    func aRigidDragShowsTheLinesAtRestMovedAlong(tool: ToolKind) {
        let members = [Self.square(100, 100, 40), Self.square(200, 120, 40)]
        let editor = grouped(members)
        editor.tool = tool
        editor.perform(.selectAll)
        editor.pointer(.began, PointerEvent(Vec2(110, 110)))
        editor.pointer(.moved, PointerEvent(Vec2(150, 190)))
        #expect(movements(editor).count == 2)
        let replaced = editor.preview.replacements.values.flatMap { $0.children ?? [] }.flatMap(\.contours)
        #expect(lines(editor) == replaced)

        // The area said to be covered is never short of what is.
        let measured = Rect.union(editor.preview.replacements.values.map { editor.geometry.styleBounds(of: $0) })
        let said = editor.previewBounds()
        #expect(measured != nil && said?.expanded(by: 1e-9).contains(measured!) == true)
        editor.pointer(.cancelled, PointerEvent(.zero))
        #expect(movements(editor).isEmpty)
    }

    @Test func aTurnedShadowStaysInsideTheAreaSaidToBeCovered() {
        var shadowed = Self.square(100, 100, 40)
        shadowed.shadow = DropShadow()
        let editor = makeEditor { $0.append(shadowed) }
        editor.tool = .rotate
        editor.perform(.selectAll)
        editor.pointer(.began, PointerEvent(Vec2(300, 120)))
        editor.pointer(.moved, PointerEvent(Vec2(120, 300)))
        let measured = Rect.union(editor.preview.replacements.values.map { editor.geometry.styleBounds(of: $0) })
        #expect(editor.previewBounds()?.contains(measured!) == true)
    }

    /// Outlines of many contours are tried only where they can be hit, which
    /// must not change what is found.
    @Test func theNearestOutlineIsFoundAmongMany() throws {
        let contours: [PathData] = (0..<60).map { i in
            let x = Double(i % 10) * 30 + 20
            let y = Double(i / 10) * 30 + 20
            let width = Double(12 + (i % 7) * 4)
            return PathData.oval(in: Rect(x: x, y: y, width: width, height: 18))
        }
        let shape = Element(content: .compoundPath(contours, Style(fill: .color(.black))))
        let editor = makeEditor { $0.append(shape) }
        for step in 0..<400 {
            let point = Vec2(Double(step * 37 % 360), Double(step * 53 % 240))
            var nearest: (distance: Double, contour: Int)?
            for (i, contour) in contours.enumerated() {
                if let found = contour.nearest(to: point), found.distance < (nearest?.distance ?? .infinity) {
                    nearest = (found.distance, i)
                }
            }
            let pick = editor.pickElement(at: point)
            if let nearest, nearest.distance <= Editor.tolerance {
                guard case .edge(let contour, _, _)? = pick?.part else {
                    Issue.record("no outline at \(point)")
                    continue
                }
                #expect(contour == nearest.contour)
            } else {
                #expect((pick != nil) == PathData.contains(point, paths: contours, fillRule: .nonZero))
            }
        }
    }
}
