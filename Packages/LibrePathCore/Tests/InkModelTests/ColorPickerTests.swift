import Testing
@testable import InkModel

struct ColorPickerTests {
    @Test func hexIsReadInBothLengths() {
        #expect(InkColor(hex: "#ff8000")?.hexString == "#ff8000")
        #expect(InkColor(hex: " 0F0 ")?.hexString == "#00ff00")
        #expect(InkColor(hex: "336699", alpha: 0.5)?.alpha == 0.5)
        for wrong in ["", "#12345", "#gggggg", "12345678"] {
            #expect(InkColor(hex: wrong) == nil)
        }
    }

    /// Dragging the knob must not drift: a colour's point gives the colour back.
    @Test func everyShadeHasItsPointOnTheDisc() {
        for saturation in [0.0, 0.25, 0.5, 0.9, 1] {
            for brightness in [0.0, 0.3, 0.6, 1] {
                let color = InkColor(hue: 0.4, saturation: saturation, brightness: brightness)
                let point = color.shadePoint
                #expect(point.x * point.x + point.y * point.y <= 1 + 1e-9)
                let back = InkColor(hue: 0.4, shadeX: point.x, shadeY: point.y)
                #expect(abs(back.saturation - saturation) < 1e-6)
                #expect(abs(back.brightness - brightness) < 1e-6)
            }
        }
    }

    @Test func pointsBeyondTheRimStayOnIt() {
        let corner = 0.5.squareRoot()
        let white = InkColor(hue: 0, shadeX: -5, shadeY: -5)
        #expect(white.saturation < 1e-6 && white.brightness > 1 - 1e-6)
        let pure = InkColor(hue: 0, shadeX: corner, shadeY: -corner)
        #expect(pure.saturation > 1 - 1e-6 && pure.brightness > 1 - 1e-6)
    }
}
