#if !canImport(ObjectiveC)
/// Stands in for Foundation's undo manager, which only Apple's platforms have. It covers what the
/// editor uses: explicit groups, each undone and redone as one step.
@MainActor
public final class UndoManager {
    private struct Action {
        let target: ObjectIdentifier
        let run: @MainActor () -> Void
    }

    private struct Group {
        var name = ""
        var actions: [Action] = []
    }

    /// There are no events to group by here.
    public var groupsByEvent = false
    /// The oldest steps are dropped beyond this many; 0 keeps all.
    public var levelsOfUndo = 0
    public private(set) var isUndoing = false
    public private(set) var isRedoing = false

    private var undoStack: [Group] = []
    private var redoStack: [Group] = []
    private var open: Group?
    /// Groups inside another one belong to it.
    private var depth = 0

    public init() {}

    public var canUndo: Bool { !undoStack.isEmpty }
    public var canRedo: Bool { !redoStack.isEmpty }
    public var undoActionName: String { undoStack.last?.name ?? "" }
    public var redoActionName: String { redoStack.last?.name ?? "" }

    public func beginUndoGrouping() {
        if depth == 0 { open = Group() }
        depth += 1
    }

    public func endUndoGrouping() {
        guard depth > 0 else { return }
        depth -= 1
        guard depth == 0, let group = open else { return }
        open = nil
        guard !group.actions.isEmpty else { return }
        if isUndoing {
            redoStack.append(group)
        } else {
            undoStack.append(group)
            if levelsOfUndo > 0, undoStack.count > levelsOfUndo { undoStack.removeFirst() }
        }
    }

    public func registerUndo<Target: AnyObject>(withTarget target: Target,
                                                handler: @escaping @MainActor (Target) -> Void) {
        precondition(open != nil, "An action has to be registered inside a group")
        // Something new makes what was undone unreachable.
        if !isUndoing, !isRedoing { redoStack.removeAll() }
        open?.actions.append(Action(target: ObjectIdentifier(target)) { [weak target] in
            if let target { handler(target) }
        })
    }

    public func setActionName(_ name: String) {
        if open != nil { open?.name = name }
    }

    public func undo() {
        guard depth == 0, let group = undoStack.popLast() else { return }
        isUndoing = true
        run(group)
        isUndoing = false
    }

    public func redo() {
        guard depth == 0, let group = redoStack.popLast() else { return }
        isRedoing = true
        run(group)
        isRedoing = false
    }

    public func removeAllActions(withTarget target: AnyObject) {
        let id = ObjectIdentifier(target)
        func without(_ stack: [Group]) -> [Group] {
            stack.compactMap { group in
                var group = group
                group.actions.removeAll { $0.target == id }
                return group.actions.isEmpty ? nil : group
            }
        }
        undoStack = without(undoStack)
        redoStack = without(redoStack)
    }

    /// What the actions register in turn becomes the way back.
    private func run(_ group: Group) {
        beginUndoGrouping()
        open?.name = group.name
        for action in group.actions.reversed() { action.run() }
        endUndoGrouping()
    }
}
#endif
