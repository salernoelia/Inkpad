import InkCanvas
import InkEditing
import InkGeometry
import InkModel
import SwiftUI

/// Measuring strips along the top and left edges of what can be seen of the
/// canvas. Guide lines are pulled out of them.
struct Rulers: View {
    let canvas: CanvasController
    let unit: DocumentUnit
    let guides: [RulerGuide]
    /// Where the corner of the rulers is in the canvas, which goes on under
    /// the toolbar.
    let origin: Vec2

    #if os(iOS)
    nonisolated static let thickness = 26.0
    #else
    nonisolated static let thickness = 20.0
    #endif

    var body: some View {
        strips
            .overlay(alignment: .top) { handle(top: true).frame(height: Self.thickness) }
            .overlay(alignment: .leading) { handle(top: false).frame(width: Self.thickness).padding(.top, Self.thickness) }
    }

    private var strips: some View {
        let viewport = canvas.viewport
        let (unit, guides, origin) = (unit, guides, origin)
        return Canvas { @Sendable context, size in
            let thickness = Self.thickness
            var edge = Path()
            edge.addRect(CGRect(x: 0, y: 0, width: size.width, height: thickness))
            edge.addRect(CGRect(x: 0, y: thickness, width: thickness, height: size.height - thickness))
            context.fill(edge, with: .style(.background))

            let pointsPerUnit = unit.pointsPerUnit
            let step = Self.step(screenPointsPerUnit: pointsPerUnit * viewport.scale)
            guard step > 0 else { return }
            let zero = viewport.toView(Vec2.zero) - origin
            let spacing = step * pointsPerUnit * viewport.scale
            var ticks = Path()
            for horizontal in [true, false] {
                let start = horizontal ? zero.x : zero.y
                let length = horizontal ? size.width : size.height
                func tick(at p: Double, long: Double) {
                    guard p > thickness, p < length else { return }
                    ticks.move(to: horizontal ? CGPoint(x: p, y: thickness - long) : CGPoint(x: thickness - long, y: p))
                    ticks.addLine(to: horizontal ? CGPoint(x: p, y: thickness) : CGPoint(x: thickness, y: p))
                }
                var index = Int(((thickness - start) / spacing).rounded(.down))
                while start + Double(index) * spacing < length {
                    let position = start + Double(index) * spacing
                    for minor in 0..<10 {
                        tick(at: position + Double(minor) * spacing / 10, long: minor == 0 ? 10 : minor == 5 ? 7 : 4)
                    }
                    // Centred over its line, and left out where the corner
                    // or the end of the ruler would cut it off.
                    let value = Double(index) * step
                    let label = context.resolve(Text(value, format: .number.precision(.fractionLength(0...3)))
                        .font(.system(size: 9, weight: .medium).monospacedDigit())
                        .foregroundStyle(.secondary))
                    let half = label.measure(in: size).width / 2 + 2
                    if position - half > thickness, position + half < length {
                        var place = context
                        if horizontal {
                            place.translateBy(x: position, y: (thickness - 10) / 2 + 0.5)
                        } else {
                            place.translateBy(x: (thickness - 10) / 2 + 0.5, y: position)
                            place.rotate(by: .degrees(-90))
                        }
                        place.draw(label, at: .zero, anchor: .center)
                    }
                    index += 1
                }
            }
            context.stroke(ticks, with: .color(.secondary.opacity(0.7)), lineWidth: 0.5)

            for guide in guides {
                let top = guide.axis == .vertical
                let at = guide.position * viewport.scale + (top ? zero.x : zero.y)
                guard at > thickness, at < (top ? size.width : size.height) else { continue }
                // Points at the line from the ruler's edge.
                let mark = [(-5.0, thickness - 7), (5, thickness - 7), (0, thickness)]
                context.fill(Path { path in
                    path.addLines(mark.map { top ? CGPoint(x: at + $0.0, y: $0.1) : CGPoint(x: $0.1, y: at + $0.0) })
                    path.closeSubpath()
                }, with: .color(Color(red: 0, green: 0.68, blue: 0.9)))
            }

            var border = Path()
            border.move(to: CGPoint(x: size.width, y: thickness))
            border.addLine(to: CGPoint(x: thickness, y: thickness))
            border.addLine(to: CGPoint(x: thickness, y: size.height))
            context.stroke(border, with: .color(.secondary.opacity(0.4)), lineWidth: 0.5)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func handle(top: Bool) -> some View {
        RulerHandle(canvas: canvas, top: top, origin: top ? origin : origin + Vec2(0, Self.thickness))
            .accessibilityElement()
            .accessibilityLabel(top ? "Horizontal ruler" : "Vertical ruler")
            .accessibilityHint("Drag out a guide")
    }

    /// A round number of units whose ticks are comfortably far apart.
    nonisolated static func step(screenPointsPerUnit: Double) -> Double {
        guard screenPointsPerUnit > 0 else { return 0 }
        let minimum = 60 / screenPointsPerUnit
        let magnitude = pow(10, floor(log10(minimum)))
        for factor in [1.0, 2, 5, 10] where factor * magnitude >= minimum {
            return factor * magnitude
        }
        return 10 * magnitude
    }
}

/// Takes drags that begin on a ruler.
private struct RulerHandle: View {
    let canvas: CanvasController
    let top: Bool
    let origin: Vec2
    @GestureState private var dragging = false
    @State private var began = false

    var body: some View {
        Color.clear
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 3)
                .updating($dragging) { _, dragging, _ in dragging = true }
                .onChanged { value in
                    if !began {
                        began = true
                        canvas.ruler(.began, top: top, at: point(value.startLocation))
                    }
                    canvas.ruler(.moved, top: top, at: point(value.location))
                }
                .onEnded { value in
                    began = false
                    canvas.ruler(.moved, top: top, at: point(value.location))
                    canvas.ruler(.ended, top: top, at: point(value.location))
                })
            // A drag the system takes away never ends.
            .onChange(of: dragging) { _, dragging in
                if !dragging, began {
                    began = false
                    canvas.ruler(.cancelled, top: top, at: .zero)
                }
            }
    }

    private func point(_ location: CGPoint) -> Vec2 { Vec2(location.x, location.y) + origin }
}
