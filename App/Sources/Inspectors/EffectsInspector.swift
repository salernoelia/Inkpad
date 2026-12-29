import InkEditing
import InkModel
import SwiftUI

/// The effects on the selected object, in the order they are applied.
struct EffectsInspector: View {
    let model: EditorModel
    @State private var adding = false
    #if os(iOS)
    /// Out of the way of the cage, which opens on the canvas.
    @Environment(\.dismiss) private var dismiss
    #endif

    #if os(iOS)
    private static let rowHeight = 48.0, buttonSide = 32.0, titleFont = Font.headline
    #else
    private static let rowHeight = 28.0, buttonSide = 18.0, titleFont = Panel.title
    #endif
    /// How far a row's capsule reaches past its icon, which lines up with the heading.
    private static let overhang = 10.0

    var body: some View {
        let effects = model.observe { $0.effectStack?.effects ?? [] }
        VStack(spacing: 4) {
            HStack {
                Text("Effects").font(Self.titleFont)
                Spacer()
                if !effects.isEmpty {
                    Button("Apply Effects", systemImage: "checkmark.circle") { model.editor.applyEffects() }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .frame(minWidth: Self.buttonSide, minHeight: Self.buttonSide)
                        .accessibilityHint("Turns the effects into ordinary outlines")
                        .help("Apply Effects")
                }
                Button("Add Effect", systemImage: "plus") { adding = true }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .frame(minWidth: Self.buttonSide, minHeight: Self.buttonSide)
                    .disabled(!model.observe { $0.canAddEffect })
                    .popover(isPresented: $adding) {
                        EffectGrid(model: model) {
                            adding = false
                            leave()
                        }
                            .presentationCompactAdaptation(.popover)
                    }
            }
            if !effects.isEmpty {
                List {
                    ForEach(effects) { row($0) }
                        .onMove { source, destination in
                            guard let from = source.first else { return }
                            model.editor.moveEffect(from: from, to: destination > from ? destination - 1 : destination)
                        }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .scrollDisabled(true)
                .environment(\.defaultMinListRowHeight, Self.rowHeight)
                .frame(height: Double(effects.count) * Self.rowHeight + 4)
                .padding(.horizontal, -Self.overhang)
            }
        }
    }

    private func adjust(_ effect: Effect) {
        model.editor.adjustEffect(effect.id)
        leave()
    }

    private func leave() {
        #if os(iOS)
        dismiss()
        #endif
    }

    private func row(_ effect: Effect) -> some View {
        let active = model.observe { $0.effectSession?.effect == effect.id }
        return HStack(spacing: 10) {
            Group {
                if case .warp(let warp) = effect.kind {
                    WarpIcon(style: warp.style, axis: warp.axis)
                } else {
                    Image(systemName: effect.kind.template.symbol)
                }
            }
            .frame(width: 30)
            Text(effect.kind.title).font(Panel.label).lineLimit(1)
            Spacer()
            Button {
                model.editor.setEffect(effect.id, enabled: !effect.enabled)
            } label: {
                Image(systemName: effect.enabled ? "eye" : "eye.slash")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(width: Self.buttonSide, height: Self.buttonSide)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(effect.enabled ? Text("Hide effect") : Text("Show effect"))
        }
        .foregroundStyle(effect.enabled ? .primary : .secondary)
        .padding(.leading, Self.overhang)
        .padding(.trailing, Self.overhang + 4)
        .frame(height: Self.rowHeight - 4)
        .background { if active { AnyShape.control.fill(Color.accentColor.opacity(0.14)) } }
        .contentShape(Capsule())
        .onTapGesture { adjust(effect) }
        .accessibilityElement(children: .contain)
        .accessibilityAction { adjust(effect) }
        .listRowSeparator(.hidden)
        .listRowInsets(EdgeInsets(top: 2, leading: 0, bottom: 2, trailing: 0))
        .listRowBackground(Color.clear)
        .swipeActions(edge: .trailing) {
            Button("Delete", role: .destructive) { model.editor.removeEffect(effect.id) }.tint(.red)
        }
        .contextMenu {
            Button("Delete", systemImage: "trash", role: .destructive) { model.editor.removeEffect(effect.id) }
        }
    }
}

/// Every effect there is, presets first.
private struct EffectGrid: View {
    let model: EditorModel
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(48), spacing: 4), count: 5), spacing: 4) {
                ForEach(WarpStyle.allCases, id: \.self) { style in
                    cell(style.title) { WarpIcon(style: style) } action: {
                        model.editor.addEffect(.warp)
                        model.editor.setEffect(.warp(Warp(style)))
                    }
                }
            }
            Divider()
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(48), spacing: 4), count: 5), spacing: 4) {
                ForEach(Effect.Kind.Template.allCases.filter { $0 != .warp }, id: \.self) { template in
                    cell(template.title) { Image(systemName: template.symbol) } action: {
                        model.editor.addEffect(template)
                    }
                }
            }
        }
        .padding(14)
    }

    private func cell(_ title: LocalizedStringResource, @ViewBuilder icon: () -> some View,
                      action: @escaping () -> Void) -> some View {
        Button {
            close()
            action()
        } label: {
            icon().frame(width: 48, height: 40).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(title))
        .help(Text(title))
    }
}
