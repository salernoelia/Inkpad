import InkModel
import SwiftUI

extension InkColor {
    var color: Color {
        let c = rgb
        return Color(.sRGB, red: c.red, green: c.green, blue: c.blue, opacity: alpha)
    }

    var platformColor: CGColor {
        let c = rgb
        return CGColor(srgbRed: c.red, green: c.green, blue: c.blue, alpha: alpha)
    }

    init?(_ cgColor: CGColor) {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let converted = cgColor.converted(to: space, intent: .defaultIntent, options: nil),
              let c = converted.components, c.count >= 4 else { return nil }
        self.init(red: Double(c[0]), green: Double(c[1]), blue: Double(c[2]), alpha: Double(c[3]))
    }
}

/// The system colour picker bound to a model colour.
struct InkColorPicker: View {
    let title: LocalizedStringKey
    let color: InkColor
    let onChange: (InkColor) -> Void

    var body: some View {
        ColorPicker(title, selection: Binding(
            get: { color.platformColor },
            set: { newValue in
                if let value = InkColor(newValue), value.hexString != color.hexString || abs(value.alpha - color.alpha) > 0.001 {
                    onChange(value)
                }
            }))
    }
}

/// Colours kept across documents.
@MainActor
@Observable
final class SwatchStore {
    static let shared = SwatchStore()

    private static let key = "swatches"
    private(set) var swatches: [InkColor]
    private static let gradientKey = "gradientSwatches"
    private(set) var gradients: [InkGradient]

    private static let initial: [InkColor] = [
        .black, InkColor(white: 0.35), InkColor(white: 0.65), .white,
        InkColor(red: 1, green: 0.23, blue: 0.19), InkColor(red: 1, green: 0.58, blue: 0),
        InkColor(red: 1, green: 0.8, blue: 0), InkColor(red: 0.2, green: 0.78, blue: 0.35),
        InkColor(red: 0, green: 0.48, blue: 1), InkColor(red: 0.35, green: 0.34, blue: 0.84),
        InkColor(red: 0.69, green: 0.32, blue: 0.87), InkColor(red: 1, green: 0.18, blue: 0.33),
    ]

    private init() {
        gradients = UserDefaults.standard.data(forKey: Self.gradientKey)
            .flatMap { try? JSONDecoder().decode([InkGradient].self, from: $0) } ?? []
        if let data = UserDefaults.standard.data(forKey: Self.key),
           let stored = try? JSONDecoder().decode([InkColor].self, from: data) {
            swatches = stored
        } else {
            swatches = Self.initial
        }
    }

    private func save() {
        UserDefaults.standard.set(try? JSONEncoder().encode(swatches), forKey: Self.key)
        UserDefaults.standard.set(try? JSONEncoder().encode(gradients), forKey: Self.gradientKey)
    }

    func add(_ gradient: InkGradient) {
        guard !gradients.contains(gradient) else { return }
        gradients.append(gradient)
        save()
    }

    func remove(_ gradient: InkGradient) {
        gradients.removeAll { $0 == gradient }
        save()
    }

    func add(_ color: InkColor) {
        guard !swatches.contains(color) else { return }
        swatches.append(color)
        save()
    }

    func remove(_ color: InkColor) {
        swatches.removeAll { $0 == color }
        save()
    }
}

struct SwatchGrid: View {
    let current: InkColor?
    let onPick: (InkColor) -> Void
    private var store = SwatchStore.shared

    init(current: InkColor?, onPick: @escaping (InkColor) -> Void) {
        self.current = current
        self.onPick = onPick
    }

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 28), spacing: 8)], spacing: 8) {
            ForEach(store.swatches, id: \.self) { swatch in
                Button {
                    onPick(swatch)
                } label: {
                    SwatchChip(fill: .color(swatch))
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Swatch \(swatch.hexString)"))
                .contextMenu {
                    Button("Remove Swatch", role: .destructive) { store.remove(swatch) }
                }
            }
            if let current {
                Button {
                    store.add(current)
                } label: {
                    Image(systemName: "plus")
                        .frame(width: 28, height: 28)
                        .background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Add Swatch")
            }
        }
    }
}

/// Saved gradients, with a button to keep the current one.
struct GradientSwatchGrid: View {
    let current: InkGradient
    let onPick: (InkGradient) -> Void
    private var store = SwatchStore.shared

    init(current: InkGradient, onPick: @escaping (InkGradient) -> Void) {
        self.current = current
        self.onPick = onPick
    }

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 28), spacing: 8)], spacing: 8) {
            ForEach(store.gradients, id: \.self) { gradient in
                Button {
                    onPick(gradient)
                } label: {
                    SwatchChip(fill: .gradient(gradient))
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Saved gradient")
                .contextMenu {
                    Button("Remove Swatch", role: .destructive) { store.remove(gradient) }
                }
            }
            Button {
                store.add(current)
            } label: {
                Image(systemName: "plus")
                    .frame(width: 28, height: 28)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Save Gradient")
        }
    }
}

/// A small preview of a fill, with a checkerboard behind translucent paint.
struct SwatchChip: View {
    let fill: Fill?

    var body: some View {
        RoundedRectangle(cornerRadius: 6)
            .fill(Color.white)
            .overlay {
                Canvas { context, size in
                    let cell = 6.0
                    for row in 0..<Int((size.height / cell).rounded(.up)) {
                        for column in 0..<Int((size.width / cell).rounded(.up)) where (row + column) % 2 == 0 {
                            context.fill(Path(CGRect(x: Double(column) * cell, y: Double(row) * cell, width: cell, height: cell)),
                                         with: .color(.gray.opacity(0.35)))
                        }
                    }
                }
            }
            .overlay { paint }
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.secondary.opacity(0.5)))
    }

    @ViewBuilder private var paint: some View {
        switch fill {
        case .color(let color):
            color.color
        case .gradient(let gradient):
            let stops = gradient.stops.map { Gradient.Stop(color: $0.color.color, location: $0.ratio) }
            if gradient.kind == .linear {
                LinearGradient(stops: stops, startPoint: .leading, endPoint: .trailing)
            } else {
                RadialGradient(stops: stops, center: .center, startRadius: 0, endRadius: 20)
            }
        case nil:
            // The conventional "none" slash.
            GeometryReader { geometry in
                Path { path in
                    path.move(to: CGPoint(x: 0, y: geometry.size.height))
                    path.addLine(to: CGPoint(x: geometry.size.width, y: 0))
                }
                .stroke(.red, lineWidth: 2)
            }
        }
    }
}
