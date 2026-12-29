import InkEditing
import SwiftUI

/// Buttons for a list of commands, for use in menus and toolbars.
struct CommandButtons: View {
    let commands: [AppCommand]
    let model: EditorModel?
    var withShortcuts = false

    var body: some View {
        ForEach(commands) { command in
            Button {
                if let model { command.perform(model) }
            } label: {
                Label {
                    Text(command.title)
                } icon: {
                    Image(systemName: command.symbol)
                }
            }
            .keyboardShortcut(withShortcuts ? command.shortcut : nil)
            .disabled(model.map { !command.isEnabled($0) } ?? true)
        }
    }
}

/// Groups of commands, separated, as one menu.
struct CommandMenuContent: View {
    let groups: [[AppCommand]]
    let model: EditorModel?
    var withShortcuts = false

    var body: some View {
        ForEach(Array(groups.enumerated()), id: \.offset) { index, group in
            if index > 0 { Divider() }
            CommandButtons(commands: group, model: model, withShortcuts: withShortcuts)
        }
    }
}

/// A menu as the editor lays it out: what applies now, and its own menus.
struct ActionMenuContent: View {
    let menu: ActionMenu
    let model: EditorModel

    var body: some View {
        let groups = model.observe { $0.sections(of: menu) }.map(CommandRegistry.make)
        CommandMenuContent(groups: groups, model: model)
        let submenus = menu.submenus.filter { submenu in model.observe { $0.offers(submenu) } }
        if !submenus.isEmpty {
            Divider()
            ForEach(submenus, id: \.self) { submenu in
                Menu {
                    // Erased, as a view cannot be typed in terms of itself.
                    AnyView(ActionMenuContent(menu: submenu, model: model))
                } label: {
                    Label {
                        Text(submenu.title)
                    } icon: {
                        Image(systemName: submenu.symbol)
                    }
                }
            }
        }
    }
}

extension ActionMenu {
    var title: LocalizedStringResource {
        switch self {
        case .objectBar, .pathBar, .pointBar, .context: "Actions"
        case .arrange: "Arrange"
        case .more, .pointMore, .overflow: "More"
        case .path: "Path"
        case .text: "Text"
        case .color: "Color"
        case .effects: "Effects"
        case .pointArrange: "Align"
        case .add: "Add"
        }
    }

    var symbol: String {
        switch self {
        case .objectBar, .pathBar, .pointBar, .context, .more, .pointMore, .overflow: "ellipsis"
        case .arrange: "square.3.layers.3d"
        case .path: "point.topleft.down.to.point.bottomright.curvepath"
        case .text: "textformat"
        case .color: "paintpalette"
        case .effects: "flag"
        case .pointArrange: "align.horizontal.left"
        case .add: "plus"
        }
    }
}

enum CommandGroups {
    @MainActor static var object: [[AppCommand]] {
        [CommandRegistry.duplication, CommandRegistry.object]
    }

    @MainActor static var arrange: [[AppCommand]] {
        [CommandRegistry.stacking, CommandRegistry.alignment, CommandRegistry.distribution]
    }

    @MainActor static var path: [[AppCommand]] {
        [CommandRegistry.path, CommandRegistry.booleans, CommandRegistry.text]
    }

    @MainActor static var color: [[AppCommand]] { [CommandRegistry.color] }
}

#if os(macOS)
/// Switches between the finished drawing and its bare outlines.
struct OutlineToggle: View {
    let model: EditorModel

    var body: some View {
        Toggle("Outline View", systemImage: "square.dashed", isOn: Binding(
            get: { model.observe { $0.drawing.settings.outlineMode } },
            set: { outline in model.editor.updateSettings { $0.outlineMode = outline } }))
        .toggleStyle(.button)
        .help("Show only outlines")
    }
}
#endif
