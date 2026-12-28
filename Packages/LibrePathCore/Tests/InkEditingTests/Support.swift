import InkEditing
import InkGeometry
import InkModel

@MainActor
func makeEditor(_ configure: (inout Drawing) -> Void = { _ in }) -> Editor {
    var drawing = Drawing(size: Size2(400, 400))
    configure(&drawing)
    return Editor(drawing: drawing)
}

extension Editor {
    func drag(_ from: Vec2, _ to: Vec2, modifiers: PointerModifiers = [], via middle: [Vec2] = []) {
        pointer(.began, PointerEvent(from, modifiers: modifiers))
        for point in middle { pointer(.moved, PointerEvent(point, modifiers: modifiers)) }
        pointer(.moved, PointerEvent(from.lerp(to: to, 0.5), modifiers: modifiers))
        pointer(.ended, PointerEvent(to, modifiers: modifiers))
    }

    func tap(_ at: Vec2, count: Int = 1, modifiers: PointerModifiers = []) {
        pointer(.began, PointerEvent(at, tapCount: count, modifiers: modifiers))
        pointer(.ended, PointerEvent(at, tapCount: count, modifiers: modifiers))
    }

    var elements: [Element] { drawing.allElements }

    /// Draws a rectangle with the shape tool and returns its identifier.
    @discardableResult
    func rectangle(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> ElementID {
        let previous = tool
        tool = .rectangle
        drag(Vec2(x, y), Vec2(x + w, y + h))
        tool = previous
        return elements.last!.id
    }

    func bounds(_ id: ElementID) -> Rect {
        geometry.bounds(of: drawing.find(id)!)!
    }
}
