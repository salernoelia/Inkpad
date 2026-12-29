#if os(macOS)
import AppKit
import InkEditing
import SwiftUI

/// One thing the palette can do, with all that is shown of it worked out beforehand, so that typing
/// has only strings to compare.
struct PaletteItem: Identifiable {
    let id: String
    let title: String
    let group: String
    let icon: Image
    let shortcut: String
    let isOn: Bool
    let isEnabled: Bool
    let perform: @MainActor () -> Void
    /// The title as it is searched: without case or accents, and split into words.
    let words: [[Character]]
    let folded: [Character]

    init(id: String, title: String, group: String, icon: Image, shortcut: String = "", isOn: Bool = false,
         isEnabled: Bool = true, perform: @escaping @MainActor () -> Void) {
        self.id = id
        self.title = title
        self.group = group
        self.icon = icon
        self.shortcut = shortcut
        self.isOn = isOn
        self.isEnabled = isEnabled
        self.perform = perform
        folded = Self.fold(title)
        words = folded.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(Array.init)
    }

    static func fold(_ text: String) -> [Character] {
        Array(text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil))
    }
}

enum PaletteSearch {
    /// The items that match, best first. What cannot be done just now comes after all that can.
    static func matches(_ query: String, in items: [PaletteItem]) -> [PaletteItem] {
        let query = PaletteItem.fold(query.trimmingCharacters(in: .whitespaces))
        guard !query.isEmpty else { return items.filter(\.isEnabled) }
        return items.enumerated()
            .compactMap { index, item in score(query, item).map { (item, $0 + (item.isEnabled ? 0 : 1000), index) } }
            .sorted { ($0.1, $0.0.folded.count, $0.2) < ($1.1, $1.0.folded.count, $1.2) }
            .map(\.0)
    }

    /// How far a title is from what was typed, or nil if it is something else.
    private static func score(_ query: [Character], _ item: PaletteItem) -> Int? {
        if item.folded.starts(with: query) { return 0 }
        // Each word typed begins a word of the title, in any order: "front bring".
        let typed = query.split(separator: " ")
        if typed.allSatisfy({ part in item.words.contains { $0.starts(with: part) } }) { return 1 }
        // First letters: "btf" for Bring to Front.
        if query.count > 1, item.words.compactMap(\.first).starts(with: query) { return 2 }
        if query.count > 1, contains(item.folded, query) { return 3 }
        return nil
    }

    private static func contains(_ text: [Character], _ part: [Character]) -> Bool {
        guard part.count <= text.count else { return false }
        return (0...(text.count - part.count)).contains { text[$0...].starts(with: part) }
    }
}

/// Everything the app can do, found by typing.
struct CommandPalette: View {
    /// Actions that belong to the window rather than to the registry.
    struct Extra {
        let id: String
        let title: LocalizedStringResource
        let symbol: String
        let shortcut: String
        var isOn = false
        let perform: @MainActor () -> Void
    }

    let model: EditorModel
    let extras: [Extra]
    let onClose: () -> Void

    @State private var query = ""
    @State private var items: [PaletteItem] = []
    @State private var shown: [PaletteItem] = []
    @State private var selected: String?
    /// The pointer lies over some row as the list moves under it, which is no choice of it.
    @State private var pointerMoved = false
    @State private var keyboard = PaletteKeyboard()

    private static let width: CGFloat = 560, row: CGFloat = 38, visibleRows: CGFloat = 9
    private static let recentKey = "paletteRecents", recentCount = 4

    var body: some View {
        GeometryReader { space in
            ZStack(alignment: .top) {
                // A click anywhere else puts it away.
                Color.black.opacity(0.001).onTapGesture { close() }
                panel
                    .frame(width: min(Self.width, space.size.width - 40))
                    .padding(.top, space.size.height * 0.14)
            }
        }
        .onAppear(perform: open)
        .transition(.opacity.combined(with: .scale(scale: 0.97, anchor: .top)))
    }

    private var panel: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                PaletteField(text: $query, prompt: String(localized: "Search tools and actions"), keyboard: keyboard,
                             onMove: move, onReturn: run, onEscape: close)
            }
            .font(.system(size: 19))
            .padding(.horizontal, 18)
            .frame(height: 56)
            Divider().opacity(0.6)
            if shown.isEmpty {
                Text("No Results").foregroundStyle(.secondary).frame(height: Self.row * 2)
            } else {
                list
            }
        }
        .clipShape(.rect(cornerRadius: 20))
        .themedGlass(cornerRadius: 20)
        .shadow(color: .black.opacity(0.28), radius: 40, y: 18)
        .onChange(of: query) { search() }
    }

    private var list: some View {
        ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(shown) { item in
                        PaletteRow(item: item, isSelected: item.id == selected)
                            .frame(height: Self.row)
                            .onTapGesture { perform(item) }
                            .onHover { if $0, pointerMoved, item.isEnabled { selected = item.id } }
                    }
                }
                .padding(8)
            }
            .scrollIndicators(.never)
            .frame(height: min(CGFloat(shown.count), Self.visibleRows) * Self.row + 16)
            .onContinuousHover { _ in pointerMoved = true }
            .onChange(of: selected) {
                if !pointerMoved, let selected { scroll.scrollTo(selected) }
            }
        }
    }

    private func open() {
        items = collect()
        search()
    }

    private func search() {
        pointerMoved = false
        shown = PaletteSearch.matches(query, in: items)
        selected = shown.first(where: \.isEnabled)?.id
    }

    /// Past what cannot be done now, so that Return always does something.
    private func move(_ step: Int) {
        let choices = shown.filter(\.isEnabled)
        guard let index = choices.firstIndex(where: { $0.id == selected }) else { return }
        pointerMoved = false
        selected = choices[(index + step + choices.count) % choices.count].id
    }

    private func run() {
        if let item = shown.first(where: { $0.id == selected }) { perform(item) }
    }

    private func perform(_ item: PaletteItem) {
        guard item.isEnabled else { return }
        var recents = UserDefaults.standard.stringArray(forKey: Self.recentKey) ?? []
        recents.removeAll { $0 == item.id }
        UserDefaults.standard.set(Array(([item.id] + recents).prefix(Self.recentCount)), forKey: Self.recentKey)
        close()
        item.perform()
    }

    private func close() {
        onClose()
        keyboard.giveBack()
    }

    // MARK: What there is

    private func collect() -> [PaletteItem] {
        let model = model
        let tools = ToolKind.allCases.map { tool in
            PaletteItem(id: "tool.\(tool.rawValue)", title: String(localized: tool.title), group: String(localized: "Tool"),
                        icon: tool.icon, shortcut: tool.key?.uppercased() ?? "", isOn: model.tool == tool) {
                model.tool = tool
            }
        }
        let commands = Self.groups.flatMap { group, commands in
            let group = String(localized: group)
            return commands.map { command in
                PaletteItem(id: command.id, title: String(localized: command.title), group: group,
                            icon: Image(systemName: command.symbol), shortcut: command.shortcut?.text ?? "",
                            isOn: command.isOn?(model) ?? false, isEnabled: command.isEnabled(model)) {
                    command.perform(model)
                }
            }
        }
        let window = extras.map { extra in
            PaletteItem(id: extra.id, title: String(localized: extra.title), group: String(localized: "Window"),
                        icon: Image(systemName: extra.symbol), shortcut: extra.shortcut, isOn: extra.isOn,
                        perform: extra.perform)
        }
        let all = tools + commands + window
        // What was used last is likely to be wanted again.
        let recents = UserDefaults.standard.stringArray(forKey: Self.recentKey) ?? []
        let first = recents.compactMap { id in all.first { $0.id == id } }
        return first + all.filter { !recents.contains($0.id) }
    }

    private static var groups: [(LocalizedStringResource, [AppCommand])] {
        typealias All = CommandRegistry
        return [
            ("Edit", All.history + All.pasteboard + All.duplication + All.selection),
            ("Object", All.object), ("Effects", All.effects),
            ("Arrange", All.stacking + All.alignment + All.distribution),
            ("Path", All.path + All.booleans), ("Text", All.text), ("Color", All.color),
            ("View", All.view + All.viewOptions + All.guides),
        ]
    }
}

/// Takes the keyboard for the palette, and gives it back to where it was.
@MainActor
private final class PaletteKeyboard {
    private weak var window: NSWindow?
    private weak var before: NSResponder?

    func take(for field: NSTextField) {
        guard let window = field.window, self.window == nil else { return }
        self.window = window
        // A field's text view is shared by all fields, this one included, and so nothing to go back to.
        let current = window.firstResponder
        before = (current as? NSTextView)?.isFieldEditor == true ? nil : current
        window.makeFirstResponder(field)
    }

    func giveBack() {
        window?.makeFirstResponder(before)
        window = nil
    }
}

/// AppKit's own field, as focus set from SwiftUI does not reliably come away from the canvas.
private struct PaletteField: NSViewRepresentable {
    @Binding var text: String
    let prompt: String
    let keyboard: PaletteKeyboard
    let onMove: (Int) -> Void
    let onReturn: () -> Void
    let onEscape: () -> Void

    final class Field: NSTextField {
        var onWindow: ((NSTextField) -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil { onWindow?(self) }
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: PaletteField

        init(_ parent: PaletteField) { self.parent = parent }

        func controlTextDidChange(_ notification: Notification) {
            if let field = notification.object as? NSTextField { parent.text = field.stringValue }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            switch selector {
            case #selector(NSResponder.moveDown): parent.onMove(1)
            case #selector(NSResponder.moveUp): parent.onMove(-1)
            case #selector(NSResponder.insertNewline): parent.onReturn()
            case #selector(NSResponder.cancelOperation): parent.onEscape()
            default: return false
            }
            return true
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> Field {
        let field = Field()
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 19)
        field.placeholderString = prompt
        field.lineBreakMode = .byTruncatingTail
        field.cell?.isScrollable = true
        field.delegate = context.coordinator
        field.onWindow = { [keyboard] in keyboard.take(for: $0) }
        return field
    }

    func updateNSView(_ field: Field, context: Context) {
        context.coordinator.parent = self
        if field.stringValue != text { field.stringValue = text }
    }
}

private struct PaletteRow: View {
    let item: PaletteItem
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 12) {
            item.icon
                .font(.system(size: 14))
                .frame(width: 22)
                .foregroundStyle(isSelected ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary))
            Text(verbatim: item.title)
            if item.isOn { Image(systemName: "checkmark").font(.system(size: 11, weight: .semibold)) }
            Spacer(minLength: 12)
            Text(verbatim: item.group)
                .font(.system(size: 11.5))
                .opacity(0.55)
            Text(verbatim: item.shortcut)
                .font(.system(size: 12).monospacedDigit())
                .opacity(0.75)
                .frame(minWidth: 40, alignment: .trailing)
        }
        .font(.system(size: 13.5))
        .lineLimit(1)
        .foregroundStyle(isSelected ? .white : .primary)
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(isSelected ? Color.accentColor : .clear, in: .rect(cornerRadius: 10))
        .opacity(item.isEnabled ? 1 : 0.4)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

extension KeyboardShortcut {
    /// As the menus write it.
    var text: String {
        var text = ""
        if modifiers.contains(.control) { text += "⌃" }
        if modifiers.contains(.option) { text += "⌥" }
        if modifiers.contains(.shift) { text += "⇧" }
        if modifiers.contains(.command) { text += "⌘" }
        return text + (key == .delete ? "⌫" : key == .return ? "↩" : String(key.character).uppercased())
    }
}
#endif
