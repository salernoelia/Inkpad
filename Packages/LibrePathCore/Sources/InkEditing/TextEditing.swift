import Foundation
import InkGeometry
import InkModel

/// Text being typed on the canvas.
struct TextSession {
    var element: ElementID
    /// The state before the typing that is not yet on the undo stack.
    var before: Editor.Snapshot
}

extension Editor {
    public var editingText: ElementID? { textSession?.element }

    public func beginTextEditing(_ id: ElementID) {
        guard textSession?.element != id else { return }
        finishPenPath()
        guard drawing.find(id)?.hasEditableText == true else { return }
        textSession = TextSession(element: id, before: snapshot)
        publishToolState()
    }

    /// Replaces the text while it is being typed. The whole session undoes as
    /// one step.
    public func typeText(_ text: String) {
        guard let id = textSession?.element, let current = drawing.find(id)?.text, current != text else { return }
        let old = snapshot
        drawing.modify(id) { $0.text = text }
        notify(changes(from: old))
    }

    public func endTextEditing() {
        guard let session = textSession else { return }
        textSession = nil
        let id = session.element
        var emptied = false
        if case .text(let box, _)? = drawing.find(id)?.content, box.text.isEmpty {
            // A box that never held anything leaves no step of its own.
            emptied = session.before.drawing.find(id)?.text?.isEmpty == true
            let old = snapshot
            drawing.removeAnywhere([id])
            selection.elements.remove(id)
            if emptied {
                var change = changes(from: old)
                change.selectionChanged = true
                notify(change)
            }
        }
        if !emptied { commit("Edit Text", from: session.before) }
        publishToolState()
    }

    /// Puts typing done so far on the undo stack, ahead of another change.
    func flushTextSession() {
        guard let session = textSession, session.before.drawing != drawing else { return }
        textSession?.before = snapshot
        register(session.before, name: "Edit Text")
    }
}

extension Editor {
    // MARK: Type on a path

    public var canPlaceTextOnPath: Bool { loneTextBox != nil || canPerform(.placeTextOnPath) }

    private var loneTextBox: ElementID? {
        let top = selectedTopLevel
        guard top.count == 1, case .text = top[0].content else { return nil }
        return top[0].id
    }

    /// Puts the selected text on the selected path. With only a text box
    /// selected, the next path tapped is used; asking again calls that off.
    public func requestTextOnPath() {
        endTextEditing()
        if textAwaitingPath != nil {
            textAwaitingPath = nil
        } else if let id = loneTextBox {
            textAwaitingPath = id
        } else {
            perform(.placeTextOnPath)
        }
        publishToolState()
    }

    func placeText(_ text: ElementID, onPathAt point: Vec2) {
        guard drawing.find(text) != nil, let pick = pickElement(at: point, excluding: [text]),
              case .path = drawing.find(pick.element)?.content else { return }
        textAwaitingPath = nil
        select([text, pick.element])
        perform(.placeTextOnPath)
        publishToolState()
    }
}
