import InkEditing
import InkGeometry
import InkModel
import SwiftUI

/// A compact bar of actions under what is selected.
///
/// On touch, with a selection tool, it starts with Select Multiple: holding it makes taps
/// add to the selection or take away from it, and a short press locks that on.
struct ActionBar: View {
    let model: EditorModel
    /// What is taken up along the edges.
    let margins: EdgeInsets
    /// What the layers cover in the top right corner.
    var panel = CGSize.zero

    #if os(iOS)
    private static let height = 44.0, button = CGSize(width: 42, height: 36), glyph = 17.0
    #else
    private static let height = 34.0, button = CGSize(width: 30, height: 26), glyph = 13.0
    #endif

    @State private var locked = false
    @State private var pressedAt: Date?
    @GestureState private var pressed = false

    /// With a keyboard at hand, Shift does it.
    private static var offersMultiple: Bool {
        #if os(iOS)
        true
        #else
        false
        #endif
    }

    var body: some View {
        let selected = model.observe { $0.actionBar != nil }
        // Tracing and the like have a bar of their own.
        let busy = model.observe { !$0.displayedSelection.isEmpty && $0.actionBar == nil }
        let drawing = model.observe { $0.isDrawingWithPen }
        let selecting = Self.offersMultiple && model.tool.selectsObjects
        // Stays while multiple selection is on, even with nothing selected.
        // A finger on empty canvas has let the selection go while it is still drawn. The bar
        // leaves then, whole, rather than first losing the buttons that no longer apply.
        let letGo = model.observe { $0.selection.isEmpty && !$0.displayedSelection.isEmpty }
        let shown = !busy && (pressed || ((locked || (selected && !drawing && !letGo)) && !model.canvas.isMoving))
        BarPlacement(model: model, margins: margins, panel: panel, holds: pressed) {
            if shown {
                HStack(spacing: 0) {
                    // Outside the part that scrolls, so it is never out of reach.
                    if selecting {
                        multiSelect.padding(.leading, 4)
                        if selected { separator }
                    }
                    // Scrolls only where the window is too narrow for every button.
                    if selected {
                        ViewThatFits(in: .horizontal) {
                            row
                            ScrollView(.horizontal) { row }.scrollIndicators(.hidden)
                        }
                    }
                }
                .padding(.trailing, selected ? 0 : 4)
                .frame(height: Self.height)
                .clipShape(Capsule())
                .transition(GlassFade())
            }
        }
        .animation(.snappy, value: shown)
        .onChange(of: pressed) { _, down in down ? press() : release() }
        .onChange(of: selecting) { _, selecting in
            if !selecting { set(locked: false) }
        }
    }

    @ViewBuilder private var multiSelect: some View {
        let on = pressed || locked
        let shape = Capsule()
        // A pointer with a plus: taps add to the selection.
        HStack(alignment: .top, spacing: 0) {
            Image(systemName: "cursorarrow").font(.system(size: 17))
            Image(systemName: "plus").font(.system(size: 9, weight: .bold))
        }
            .foregroundStyle(on ? Color.white : Color.primary)
            .frame(width: 44, height: 36)
            .background(on ? Color.accentColor : .clear, in: shape)
            .contentShape(shape)
            .gesture(DragGesture(minimumDistance: 0).updating($pressed) { _, pressed, _ in pressed = true })
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Select Multiple")
            .accessibilityHint("Hold while tapping objects, or tap to keep on")
            .accessibilityAddTraits(locked ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { set(locked: !locked) }
            .help("Select Multiple")
    }

    private func press() {
        pressedAt = .now
        model.editor.addsToSelection = true
    }

    private func release() {
        let short = pressedAt.map { Date.now.timeIntervalSince($0) < 0.3 } ?? false
        set(locked: short ? !locked : locked)
    }

    private func set(locked: Bool) {
        self.locked = locked
        model.editor.addsToSelection = locked
    }

    /// The bar the editor says belongs to the selection, laid out as it says.
    private var row: some View {
        HStack(spacing: 2) {
            if let bar = model.observe({ $0.actionBar }) {
                let sections = model.observe { $0.sections(of: bar) }
                Each(Array(sections.enumerated()), id: \.offset) { index, section in
                    if index > 0 { separator }
                    Each(section, id: \.self) { item($0) }
                }
                Each(bar.submenus.filter { menu in model.observe { $0.offers(menu) } }, id: \.self) { menu($0) }
            }
        }
            .padding(.trailing, 6)
            .padding(.leading, Self.offersMultiple && model.tool.selectsObjects ? 0 : 6)
            .padding(.vertical, 4)
    }

    @ViewBuilder private func item(_ action: MenuAction) -> some View {
        let command = CommandRegistry.command(action)
        switch action {
        // The two kinds of point are words, lit for what the picked ones are.
        case .smoothAnchors:
            kind("Curve", .smoothAnchors, .smoothAnchors, current: allCurves)
        case .cornerAnchors:
            let single = model.observe { $0.selection.nodes.count == 1 }
            kind("Corner", .cornerAnchors, .cornerAnchors,
                 current: !allCurves && (single || model.observe { !$0.canPerform(.cornerAnchors) }))
        case .delete, .deleteAnchors:
            button(command).foregroundStyle(Color.red)
        case .textOnPath:
            button(command)
                .foregroundStyle(model.observe { $0.textAwaitingPath != nil } ? Color.accentColor : .primary)
        default:
            button(command)
        }
    }

    private var allCurves: Bool {
        model.observe { !$0.canPerform(.smoothAnchors) }
    }

    private func kind(_ title: LocalizedStringKey, _ command: Command, _ action: MenuAction, current: Bool) -> some View {
        Button {
            model.perform(command)
        } label: {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, Self.button.width / 3)
                .frame(height: Self.button.height)
                .background(current ? AnyShapeStyle(.fill.tertiary) : AnyShapeStyle(.clear), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(current ? .isSelected : [])
        .tooltip(CommandRegistry.command(action).tip)
    }

    private var separator: some View {
        Rectangle()
            .fill(.separator)
            .frame(width: 1, height: Self.height * 0.55)
            .padding(.horizontal, Self.height / 6)
    }

    private func button(_ command: AppCommand) -> some View {
        Button {
            command.perform(model)
        } label: {
            icon(command.symbol)
        }
        .buttonStyle(HoverButtonStyle())
        .disabled(!command.isEnabled(model))
        .accessibilityLabel(Text(command.title))
        .tooltip(command.tip)
    }

    private func menu(_ menu: ActionMenu) -> some View {
        Menu {
            ActionMenuContent(menu: menu, model: model)
        } label: {
            icon(menu.symbol)
        }
        .menuOrder(.fixed)
        .menuIndicator(.hidden)
        .menuStyle(.button)
        .buttonStyle(HoverButtonStyle())
        .accessibilityLabel(Text(menu.title))
        .tooltip(Tip(menu.title, menu.use))
    }

    private func icon(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: Self.glyph))
            .frame(width: Self.button.width, height: Self.button.height)
            .contentShape(Rectangle())
    }
}

/// Keeps the bar by the selection as the view moves. The bar is handed to it ready made, so
/// that a pan moves the buttons without building them again.
private struct BarPlacement<Bar: View>: View {
    let model: EditorModel
    let margins: EdgeInsets
    let panel: CGSize
    /// Whether to stay put: the bar must not run away from the finger holding Select Multiple.
    let holds: Bool
    @ViewBuilder let bar: Bar
    /// Where the selection was when the holding began.
    @State private var held: CGRect?

    var body: some View {
        // Asked for here, as a pan does not change it. The grips on a selection keep their
        // size on screen, so a zoom does.
        _ = model.canvas.zoomScale
        let outline = model.observe { $0.selectionOutline }
        return GeometryReader { space in
            BesideSelection(target: held ?? target(outline, in: space), margins: margins, panel: panel) { bar }
                .onChange(of: holds) { _, holds in held = holds ? target(outline, in: space) : nil }
        }
    }

    /// The selection as it lies in `space`, which begins below the toolbar while the canvas runs
    /// on under it.
    private func target(_ outline: [Vec2], in space: GeometryProxy) -> CGRect? {
        guard !outline.isEmpty else { return nil }
        let points = outline.map(model.canvas.viewport.toView)
        let start = CGRect(x: points[0].x, y: points[0].y, width: 0, height: 0)
        return points.reduce(start) { $0.union(CGRect(x: $1.x, y: $1.y, width: 0, height: 0)) }
            .offsetBy(dx: -space.safeAreaInsets.leading, dy: -space.safeAreaInsets.top)
    }
}

/// Puts its content under `target`, or over it where there is no room, and at the top without one.
/// What fills the screen has it on top near the bottom edge.
private struct BesideSelection: Layout {
    let target: CGRect?
    let margins: EdgeInsets
    let panel: CGSize

    private static let gap = 16.0

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let left = bounds.minX + margins.leading
        let top = bounds.minY + margins.top, bottom = bounds.maxY - margins.bottom
        let target = target?.offsetBy(dx: bounds.minX, dy: bounds.minY)
        for view in subviews {
            func measure(upTo right: CGFloat) -> CGSize {
                view.sizeThatFits(ProposedViewSize(width: max(0, right - left), height: max(0, bottom - top)))
            }
            var right = bounds.maxX - margins.trailing
            var size = measure(upTo: right)
            let lowest = max(top, bottom - size.height)
            var y = top
            if let target {
                let below = target.maxY + Self.gap, above = target.minY - Self.gap - size.height
                y = min(lowest, max(top, below > lowest && above >= top ? above : below))
            }
            // Only beside the panel does it have to make do with less width.
            if y < bounds.minY + panel.height {
                right -= panel.width
                size = measure(upTo: right)
            }
            let x = min(max(left, right - size.width), max(left, (target?.midX ?? bounds.midX) - size.width / 2))
            view.place(at: CGPoint(x: x.rounded(), y: y.rounded()), proposal: ProposedViewSize(size))
        }
    }
}

/// A plain button that lights up under the pointer.
struct HoverButtonStyle: ButtonStyle {
    var cornerRadius: CGFloat?

    func makeBody(configuration: Configuration) -> some View {
        Face(configuration: configuration, shape: cornerRadius.map { AnyShape(.rect(cornerRadius: $0)) } ?? AnyShape(.capsule))
    }

    private struct Face: View {
        let configuration: Configuration
        let shape: AnyShape
        @State private var hovering = false
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .background(hovering && isEnabled ? AnyShapeStyle(.fill.tertiary) : AnyShapeStyle(.clear), in: shape)
                .opacity(isEnabled ? (configuration.isPressed ? 0.5 : 1) : 0.35)
                .contentShape(shape)
                #if os(macOS)
                .onHover { hovering = $0 }
                #endif
        }
    }
}
