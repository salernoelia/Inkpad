import Foundation
import InkGeometry

/// Parses `transform` and `gradientTransform` attributes.
public enum SVGTransformParser {
    /// Functions apply right to left, as in SVG. A function that is unknown or
    /// has unusable arguments is skipped.
    public static func parse(_ string: String) -> Transform {
        var result = Transform.identity
        var scanner = SVGScanner(string)
        while true {
            scanner.skipSeparators()
            var name = ""
            while let b = scanner.peek, b != UInt8(ascii: "("), !SVGScanner.isSpace(b), b != UInt8(ascii: ",") {
                name.unicodeScalars.append(UnicodeScalar(b))
                scanner.index += 1
            }
            scanner.skipSpaces()
            guard !name.isEmpty, scanner.consume(UInt8(ascii: "(")) else { break }
            var v: [Double] = []
            while v.count < 7, let n = scanner.number() { v.append(n) }
            scanner.skipSeparators()
            guard scanner.consume(UInt8(ascii: ")")) else { break }
            if let t = transform(name, v) {
                let combined = t.concatenating(result)
                if isFinite(combined) { result = combined }
            }
        }
        return result
    }

    static func isFinite(_ t: Transform) -> Bool {
        [t.a, t.b, t.c, t.d, t.tx, t.ty].allSatisfy { $0.isFinite && abs($0) <= 1e12 }
    }

    private static func transform(_ name: String, _ v: [Double]) -> Transform? {
        let radians = Double.pi / 180
        switch name {
        case "matrix" where v.count == 6:
            return Transform(a: v[0], b: v[1], c: v[2], d: v[3], tx: v[4], ty: v[5])
        case "translate" where v.count == 1 || v.count == 2:
            return .translation(v[0], v.count > 1 ? v[1] : 0)
        case "scale" where v.count == 1 || v.count == 2:
            return .scale(v[0], v.count > 1 ? v[1] : v[0])
        case "rotate" where v.count == 1:
            return .rotation(v[0] * radians)
        case "rotate" where v.count == 3:
            return .rotation(v[0] * radians, around: Vec2(v[1], v[2]))
        case "skewX" where v.count == 1:
            return Transform(a: 1, b: 0, c: tan(v[0] * radians), d: 1, tx: 0, ty: 0)
        case "skewY" where v.count == 1:
            return Transform(a: 1, b: tan(v[0] * radians), c: 0, d: 1, tx: 0, ty: 0)
        default:
            return nil
        }
    }
}
