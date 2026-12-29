import Foundation
import InkGeometry
import InkModel

/// A gradient definition with inherited attributes resolved.
struct SVGGradient {
    var radial: Bool
    var stops: [GradientStop]
    var attributes: [String: String]
    var transform: Transform
}

extension SVGConverter {
    /// Fill and stroke of a painted node. `bounds` is in user space and is used
    /// by gradients given relative to the object.
    mutating func paint(_ node: SVGNode, in context: SVGContext, bounds: Rect?, strokeScale: Double) -> Style {
        var style = Style()

        let ruleKey = context.clipping ? "clip-rule" : "fill-rule"
        if context.style[ruleKey] == "evenodd" { style.fillRule = .evenOdd }

        let fillOpacity = opacity(context.style["fill-opacity"])
        (style.fill, style.fillTransform) = resolve(context.style["fill"] ?? "#000", opacity: fillOpacity,
                                                    in: context, bounds: bounds)

        let strokeSource = context.style["stroke"] ?? "none"
        let (stroke, _) = resolve(strokeSource, opacity: opacity(context.style["stroke-opacity"]), in: context, bounds: bounds)
        let color: InkColor
        switch stroke {
        case nil: return style
        case .color(let c): color = c
        case .gradient(let g):
            warn("Gradient strokes are not supported; using a single colour")
            color = g.stops[0].color
        case .pattern:
            warn("Pattern strokes are not supported; using black")
            color = .black
        }

        let scale = strokeScale.isFinite && strokeScale > 0 ? strokeScale : 1
        func length(_ value: String) -> Double? { SVGValues.length(value, relativeTo: context.diagonal) }
        func dashes(_ value: String) -> [Double] {
            let parts = value.split(whereSeparator: { $0 == "," || $0.isWhitespace }).map { length(String($0)) }
            let lengths = parts.compactMap { $0 }
            guard lengths.count == parts.count, lengths.count <= 1000, lengths.allSatisfy({ $0 >= 0 }) else { return [] }
            return lengths.map { $0 * scale }
        }
        var line = LineStyle(width: 1, cap: .butt, join: .miter, color: color)
        line.width = min(1e6, max(0, (context.style["stroke-width"].flatMap(length) ?? 1) * scale))
        switch context.style["stroke-linecap"] {
        case "round": line.cap = .round
        case "square": line.cap = .square
        default: line.cap = .butt
        }
        switch context.style["stroke-linejoin"] {
        case "round": line.join = .round
        case "bevel": line.join = .bevel
        default: line.join = .miter
        }
        if let exact = node["inkpad:dash"] {
            line.dash = dashes(exact)
        } else if let value = context.style["stroke-dasharray"], value != "none" {
            line.dash = dashes(value)
            if line.dash.allSatisfy({ $0 == 0 }) { line.dash = [] }
        }
        style.stroke = line
        return style
    }

    private mutating func resolve(_ source: String, opacity: Double, in context: SVGContext,
                                  bounds: Rect?) -> (Fill?, FillTransform?) {
        let value = source.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.isEmpty || value == "none" { return (nil, nil) }
        if let reference = Self.funcIRI(value) {
            if let node = document.ids[reference.id], node.name == "linearGradient" || node.name == "radialGradient" {
                return gradientPaint(node, opacity: opacity, in: context, bounds: bounds)
            }
            if let node = document.ids[reference.id], node.name == "pattern",
               let paint = patternPaint(node, in: context, bounds: bounds) {
                return paint
            }
            guard !reference.rest.isEmpty else {
                warn("Unusable paint \(value)")
                return (nil, nil)
            }
            return resolve(reference.rest, opacity: opacity, in: context, bounds: bounds)
        }
        var color: InkColor
        if value.lowercased() == "currentcolor" {
            color = context.style["color"].flatMap(SVGValues.color) ?? .black
        } else if let parsed = SVGValues.color(value) {
            color = parsed
        } else {
            // The legacy importer paints what it cannot read in red.
            warn("Unrecognised paint \(value)")
            color = .red
        }
        return (.color(color.withAlpha(color.alpha * opacity)), nil)
    }

    /// Follows `href` so that attributes and stops can be inherited.
    private mutating func gradient(_ node: SVGNode) -> SVGGradient? {
        if let cached = gradientCache[ObjectIdentifier(node)] { return cached }
        var attributes: [String: String] = [:]
        var stopOwner: SVGNode?
        var seen: Set<ObjectIdentifier> = []
        var current: SVGNode? = node
        while let link = current, seen.count < 32, seen.insert(ObjectIdentifier(link)).inserted {
            guard link.name == "linearGradient" || link.name == "radialGradient" else { break }
            attributes.merge(link.attributes) { nearer, _ in nearer }
            if stopOwner == nil, link.children.contains(where: { $0.name == "stop" }) { stopOwner = link }
            current = link.linkedID.flatMap { document.ids[$0] }
        }

        var stops: [GradientStop] = []
        var previous = 0.0
        for stop in (stopOwner?.children ?? []).prefix(1000) where stop.name == "stop" {
            let offset = stop["offset"].flatMap { SVGValues.length($0, relativeTo: 1) } ?? 0
            previous = min(1, max(previous, offset))
            let source = stop["stop-color"] ?? "#000"
            let color = SVGValues.color(source) ?? (source == "none" ? .clear : .black)
            stops.append(GradientStop(color: color.withAlpha(color.alpha * opacity(stop["stop-opacity"])), ratio: previous))
        }
        let result = stops.isEmpty ? nil
            : SVGGradient(radial: node.name == "radialGradient", stops: stops, attributes: attributes,
                          transform: attributes["gradientTransform"].map(SVGTransformParser.parse) ?? .identity)
        gradientCache[ObjectIdentifier(node)] = .some(result)
        return result
    }

    private mutating func gradientPaint(_ node: SVGNode, opacity: Double, in context: SVGContext,
                                        bounds: Rect?) -> (Fill?, FillTransform?) {
        guard let definition = gradient(node) else { return (nil, nil) }
        let attributes = definition.attributes
        let boxRelative = attributes["gradientUnits"] != "userSpaceOnUse"

        func value(_ key: String, _ fallback: Double, _ bound: Double) -> Double {
            let reference = boxRelative ? 1 : bound
            guard let source = attributes[key], let v = SVGValues.length(source, relativeTo: reference) else {
                return fallback * reference
            }
            return v
        }

        let width = context.viewport.width, height = context.viewport.height
        let start: Vec2, end: Vec2
        if definition.radial {
            let center = Vec2(value("cx", 0.5, width), value("cy", 0.5, height))
            let radius = value("r", 0.5, context.diagonal)
            guard radius >= 0 else { return (nil, nil) }
            start = center
            if let x = attributes["inkpad:x2"].flatMap({ Double($0) }), let y = attributes["inkpad:y2"].flatMap({ Double($0) }),
               x.isFinite, y.isFinite {
                end = Vec2(x, y)
            } else {
                end = center + Vec2(radius, 0)
            }
        } else {
            start = Vec2(value("x1", 0, width), value("y1", 0, height))
            end = Vec2(value("x2", 1, width), value("y2", 0, height))
        }

        var transform = definition.transform
        if boxRelative {
            guard let box = bounds, box.width > 0, box.height > 0 else {
                let color = definition.stops[definition.stops.count - 1].color
                return (.color(color.withAlpha(color.alpha * opacity)), nil)
            }
            transform = transform.concatenating(.scale(box.width, box.height)).concatenating(.translation(box.origin))
        }
        transform = transform.concatenating(context.transform)
        guard SVGTransformParser.isFinite(transform) else { return (nil, nil) }

        let stops = definition.stops.map {
            GradientStop(color: $0.color.withAlpha($0.color.alpha * opacity), ratio: $0.ratio)
        }
        return (.gradient(InkGradient(kind: definition.radial ? .radial : .linear, stops: stops)),
                FillTransform(start: start, end: end, transform: transform))
    }
}
