#if os(macOS)
import AppKit
import InkCanvas
import InkEditing
import InkGeometry
import InkModel
import Testing

/// Real AppKit events, so that flipped coordinates and key codes are covered.
@MainActor @Suite(.serialized) struct MacInputTests {
    @MainActor private struct Fixture {
        let controller: CanvasController
        let window: NSWindow
        let view: CanvasNSView

        init() {
            controller = CanvasController(editor: Editor(drawing: Drawing(size: Size2(400, 400))))
            window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 600), styleMask: [.titled],
                              backing: .buffered, defer: true)
            view = CanvasNSView(controller: controller)
            window.isReleasedWhenClosed = false
            window.contentView = view
            view.layoutSubtreeIfNeeded()
            view.layout()
        }

        var elements: [Element] { controller.editor.drawing.layers.flatMap(\.elements) }

        /// `point` is measured from the top left of the view, as drawn.
        func mouse(_ type: NSEvent.EventType, _ point: Vec2) {
            let location = view.convert(NSPoint(x: point.x, y: point.y), to: nil)
            let event = NSEvent.mouseEvent(with: type, location: location, modifierFlags: [], timestamp: 0,
                                           windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                                           clickCount: 1, pressure: 1)!
            switch type {
            case .leftMouseDown: view.mouseDown(with: event)
            case .leftMouseDragged: view.mouseDragged(with: event)
            default: view.mouseUp(with: event)
            }
        }

        func key(_ characters: String, code: UInt16, flags: NSEvent.ModifierFlags = []) {
            let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                                         windowNumber: window.windowNumber, context: nil, characters: characters,
                                         charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)!
            view.keyDown(with: event)
        }
    }

    @Test func draggingDrawsWhereThePointerWas() throws {
        let fixture = Fixture()
        fixture.controller.editor.tool = .rectangle
        let viewport = fixture.controller.viewport
        let from = viewport.toView(Vec2(50, 60))
        let to = viewport.toView(Vec2(150, 120))
        fixture.mouse(.leftMouseDown, from)
        fixture.mouse(.leftMouseDragged, to)
        fixture.mouse(.leftMouseUp, to)

        let element = try #require(fixture.elements.first)
        let geometry = fixture.controller.editor.geometry
        let bounds = try #require(geometry.bounds(of: element))
        #expect(abs(bounds.minX - 50) < 0.5 && abs(bounds.minY - 60) < 0.5)
        #expect(abs(bounds.maxX - 150) < 0.5 && abs(bounds.maxY - 120) < 0.5)
    }

    @Test func arrowKeysNudgeAndDeleteRemoves() throws {
        let fixture = Fixture()
        fixture.controller.editor.paste([Element(content: .path(.rectangle(Rect(x: 10, y: 10, width: 20, height: 20)),
                                                                Style(fill: .color(.black))))])
        func top() -> Double {
            fixture.controller.editor.geometry.bounds(of: fixture.elements[0])!.minY
        }
        let start = top()
        fixture.key("\u{F701}", code: 125)
        #expect(abs(top() - start - 1) < 1e-9)
        fixture.key("\u{F700}", code: 126, flags: .shift)
        #expect(abs(top() - start + 9) < 1e-9)
        fixture.key("\u{7F}", code: 51)
        #expect(fixture.elements.isEmpty)
    }
}
#endif
