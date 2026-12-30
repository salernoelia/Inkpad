import InkEditing
import InkGeometry
import InkModel
import Testing

/// Rules every bar and menu keeps. They walk `MenuAction.allCases` and
/// `MenuScenario.all`, so new actions and situations are checked unasked.
@MainActor @Suite struct MenuTests {
    /// What a bar leaves to other places on purpose. An action that applies but
    /// is neither listed nor named here fails `nothingUsefulIsMissing`.
    private static func leftOut(of bar: ActionMenu) -> Set<MenuAction> {
        /// About whole objects, which the point pointer is not.
        let objectsOnly: Set<MenuAction> = [
            .cut, .copy, .duplicate, .duplicateInPlace, .transformAgain, .duplicateTransform,
            .focus, .group, .ungroup, .separate, .compound, .releaseCompound, .mask, .releaseMask, .flatten, .releaseCopies,
            .forward, .front, .backward, .back, .textOnPath, .editText, .outlines, .resetText,
            .desaturate, .invert, .hueSaturation, .colorBalance,
        ]
        return switch bar {
        case .pathBar: objectsOnly.union(Set<MenuAction>.aligning).union(Set<MenuAction>.distributing).union(Set<MenuAction>.booleans).union(Set<MenuAction>.blending)
            .union([.flipH, .flipV])
        // Connect does what Join would, and picked points are not objects to delete.
        case .pointBar: objectsOnly.union(Set<MenuAction>.booleans).union(Set<MenuAction>.blending).union([.delete, .join, .outlineStroke])
        default: []
        }
    }

    private func listed(_ editor: Editor) -> [MenuAction] {
        editor.actionBar.map { $0.allActions.filter(editor.isListed) } ?? []
    }

    /// Everything a command could change that a person would see.
    private func state(_ editor: Editor) -> String {
        "\(editor.drawing) \(editor.selection) \(String(describing: editor.textAwaitingPath))"
            + " \(String(describing: editor.editingText)) \(String(describing: editor.copiedEffects))"
            + " \(String(describing: editor.simplifySession)) \(String(describing: editor.traceSession)) \(String(describing: editor.focus))"
    }

    // MARK: The catalogue

    @Test(arguments: MenuAction.allCases)
    func everyActionIsInSomeMenu(action: MenuAction) {
        #expect(ActionMenu.allCases.contains { $0.allActions.contains(action) })
    }

    @Test(arguments: ActionMenu.allCases)
    func noMenuListsAnActionTwice(menu: ActionMenu) {
        let actions = menu.allActions
        #expect(Set(actions).count == actions.count)
        #expect(!actions.isEmpty)
    }

    @Test(arguments: MenuAction.allCases)
    func everyActionIsCarriedOutSomewhere(action: MenuAction) {
        // By a command, by the app, or by the editor's own text handling.
        #expect(action.command != nil || action.isHandledByApp || [.focus, .textOnPath, .editText].contains(action))
    }

    @Test func noTwoActionsRunTheSameCommand() {
        let commands = MenuAction.allCases.compactMap(\.command)
        #expect(Set(commands).count == commands.count)
    }

    @Test func everyToolSitsOnExactlyOneRailButton() {
        let grouped = ToolKind.groups.flatMap { $0 }
        #expect(Set(grouped) == Set(ToolKind.allCases))
        #expect(grouped.count == ToolKind.allCases.count)
    }

    // MARK: Each situation

    @Test(arguments: MenuScenario.all)
    func theRightBarShows(scenario: MenuScenario) {
        #expect(scenario.make().actionBar == scenario.bar)
    }

    @Test(arguments: MenuScenario.all)
    func exactlyTheExpectedActionsAreListed(scenario: MenuScenario) {
        let actual = Set(listed(scenario.make()))
        let missing = scenario.listed.subtracting(actual).map(\.rawValue).sorted()
        let extra = actual.subtracting(scenario.listed).map(\.rawValue).sorted()
        #expect(missing.isEmpty, "not listed")
        #expect(extra.isEmpty, "listed though not expected")
    }

    @Test(arguments: MenuScenario.all)
    func nothingUsefulIsMissing(scenario: MenuScenario) {
        let editor = scenario.make()
        guard let bar = editor.actionBar else { return }
        let reachable = Set(bar.allActions + ActionMenu.overflow.allActions + ActionMenu.add.allActions)
        let unreachable = MenuAction.allCases.filter {
            editor.isAvailable($0) && !reachable.contains($0) && !Self.leftOut(of: bar).contains($0)
        }
        #expect(unreachable.isEmpty)
    }

    @Test(arguments: MenuScenario.all)
    func everyListedActionDoesSomething(scenario: MenuScenario) {
        for action in listed(scenario.make()) where !action.isHandledByApp {
            let editor = scenario.make()
            // The kinds of point stay listed to show which the points are.
            guard editor.isAvailable(action) else { continue }
            let before = state(editor)
            editor.run(action)
            #expect(state(editor) != before, "\(action.rawValue) did nothing")
        }
    }

    @Test(arguments: MenuScenario.all)
    func oneUndoTakesBackAnyChange(scenario: MenuScenario) {
        for action in listed(scenario.make()) where !action.isHandledByApp {
            let editor = scenario.make()
            guard editor.isAvailable(action) else { continue }
            let before = editor.drawing
            editor.run(action)
            guard editor.drawing != before else { continue }
            editor.undo()
            #expect(editor.drawing == before, "undoing \(action.rawValue)")
        }
    }

    @Test(arguments: MenuScenario.all)
    func menusShowOnlyWhatIsListed(scenario: MenuScenario) {
        let editor = scenario.make()
        for menu in ActionMenu.allCases {
            let sections = editor.sections(of: menu)
            #expect(sections.allSatisfy { !$0.isEmpty && $0.allSatisfy(editor.isListed) })
            #expect(editor.offers(menu) == menu.allActions.contains(where: editor.isListed))
        }
    }

    // MARK: Menus away from the bar

    @Test func theOverflowMenuSelects() {
        let editor = makeEditor()
        editor.rectangle(10, 10, 50, 50)
        editor.select([])
        #expect(editor.sections(of: .overflow) == [[.selectAll, .selectLayer]])
        editor.run(.selectAll)
        #expect(editor.sections(of: .overflow) == [[.selectAll, .selectLayer, .selectNone]])
    }

    @Test func pasteIsAlwaysOffered() {
        #expect(makeEditor().sections(of: .add) == [[.paste]])
    }

    @Test func transformAgainAppearsAfterATransform() {
        let editor = Fixture.selected([Fixture.box(50, 50)])
        #expect(!editor.isListed(.transformAgain))
        editor.perform(.nudge(Vec2(5, 0)))
        #expect(editor.isListed(.transformAgain))
        #expect(editor.actionBar?.allActions.contains(.transformAgain) == true)
    }

    // MARK: Tool settings

    @Test(arguments: ToolSetting.allCases)
    func everySettingBelongsToATool(setting: ToolSetting) {
        #expect(ToolKind.allCases.contains { $0.settings.contains(setting) })
    }

    @Test(arguments: ToolKind.allCases.filter(\.isShape))
    func eachShapeSettingChangesWhatIsDrawn(tool: ToolKind) {
        func drawn(_ change: (inout ToolOptions) -> Void) -> PathData? {
            let editor = makeEditor()
            editor.tool = tool
            change(&editor.options)
            editor.drag(Vec2(100, 100), Vec2(220, 200))
            return editor.elements.last?.path
        }
        let plain = drawn { _ in }
        for setting in tool.settings {
            let changed = drawn { options in
                switch setting {
                case .cornerRadius: options.cornerRadius = 20
                case .polygonSides: options.polygonSides += 2
                case .starPoints: options.starPoints += 2
                case .starInnerRatio: options.starInnerRatio = 0.3
                case .spiralDecay: options.spiralDecay = 40
                // Not shapes: see the tests of those tools.
                case .eraserSize, .smoothing, .widthSource, .thinEnd, .widthProfile: break
                }
            }
            #expect(changed != plain, "\(setting.rawValue)")
        }
    }
}
