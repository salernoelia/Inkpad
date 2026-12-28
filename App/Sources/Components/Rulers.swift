import InkCanvas
import InkGeometry
import InkModel
import SwiftUI

/// Measuring strips along the top and left edges of the canvas.
struct Rulers: View {
    let canvas: CanvasController
    let unit: DocumentUnit

    static let thickness = 22.0

    var body: some View {
        let viewport = canvas.viewport
        Canvas { context, size in
            let background = GraphicsContext.Shading.style(.bar)
            context.fill(Path(CGRect(x: 0, y: 0, width: size.width, height: Self.thickness)), with: background)
            context.fill(Path(CGRect(x: 0, y: 0, width: Self.thickness, height: size.height)), with: background)

            let pointsPerUnit = unit.pointsPerUnit
            let step = Self.step(screenPointsPerUnit: pointsPerUnit * viewport.scale)
            guard step > 0 else { return }
            let origin = viewport.toView(Vec2.zero)
            var ticks = Path()
            for horizontal in [true, false] {
                let start = horizontal ? origin.x : origin.y
                let length = horizontal ? size.width : size.height
                let spacing = step * pointsPerUnit * viewport.scale
                var index = Int(((Self.thickness - start) / spacing).rounded(.down)) - 1
                while true {
                    let position = start + Double(index) * spacing
                    if position > length { break }
                    for minor in 0..<5 {
                        let p = position + Double(minor) * spacing / 5
                        guard p > Self.thickness, p < length else { continue }
                        let tick = minor == 0 ? Self.thickness : 6.0
                        ticks.move(to: horizontal ? CGPoint(x: p, y: Self.thickness - tick) : CGPoint(x: Self.thickness - tick, y: p))
                        ticks.addLine(to: horizontal ? CGPoint(x: p, y: Self.thickness) : CGPoint(x: Self.thickness, y: p))
                    }
                    let value = Double(index) * step
                    let label = Text(value, format: .number.precision(.fractionLength(0...2)))
                        .font(.system(size: 9).monospacedDigit())
                        .foregroundStyle(.secondary)
                    if horizontal, position >= Self.thickness {
                        context.draw(label, at: CGPoint(x: position + 3, y: 6), anchor: .leading)
                    } else if !horizontal, position >= Self.thickness {
                        var rotated = context
                        rotated.translateBy(x: 6, y: position + 3)
                        rotated.rotate(by: .degrees(90))
                        rotated.draw(label, at: .zero, anchor: .leading)
                    }
                    index += 1
                }
            }
            context.stroke(ticks, with: .color(.secondary.opacity(0.6)), lineWidth: 0.5)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// A round number of units whose ticks are comfortably far apart.
    static func step(screenPointsPerUnit: Double) -> Double {
        guard screenPointsPerUnit > 0 else { return 0 }
        let minimum = 60 / screenPointsPerUnit
        let magnitude = pow(10, floor(log10(minimum)))
        for factor in [1.0, 2, 5, 10] where factor * magnitude >= minimum {
            return factor * magnitude
        }
        return 10 * magnitude
    }
}
