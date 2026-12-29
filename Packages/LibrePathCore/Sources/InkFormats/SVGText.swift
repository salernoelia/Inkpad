import Foundation
import InkGeometry
import InkModel

/// A run of characters that share a style and need no repositioning.
private struct TextPiece {
    var text = ""
    var node: SVGNode
    var context: SVGContext
    var x: Double?
    var y: Double?
    var dx = 0.0
    var dy = 0.0
    var rotation = 0.0
}

/// The per-character positioning lists of one `text` or `tspan` element.
private struct Positions {
    var x: [Double] = []
    var y: [Double] = []
    var dx: [Double] = []
    var dy: [Double] = []
    var rotate: [Double] = []
    var used = 0

    var currentX: Double? { used < x.count ? x[used] : nil }
    var currentY: Double? { used < y.count ? y[used] : nil }
    var currentDX: Double? { used < dx.count ? dx[used] : nil }
    var currentDY: Double? { used < dy.count ? dy[used] : nil }
}

/// Flattens the content of a `text` element, collapsing white space as it goes.
private struct TextCollector {
    static let maximumCharacters = 100_000
    static let maximumPieces = 5_000

    var pieces: [TextPiece] = []
    var positions: [Positions] = []
    var lastWasSpace = true
    var count = 0
    /// Set when a new element starts, so that it does not join the previous piece.
    var breakBefore = true

    mutating func append(_ string: String, node: SVGNode, context: SVGContext) {
        let preserve = context.style["xml:space"] == "preserve"
        for character in string {
            var character = character
            if character.isNewline || character == "\t" { character = " " }
            if character == " ", !preserve, lastWasSpace { continue }
            lastWasSpace = character == " "
            guard count < Self.maximumCharacters else { return }
            count += 1

            func innermost(_ value: (Positions) -> Double?) -> Double? {
                for frame in positions.reversed() {
                    if let v = value(frame) { return v }
                }
                return nil
            }
            let x = innermost(\.currentX), y = innermost(\.currentY)
            let dx = innermost(\.currentDX), dy = innermost(\.currentDY)
            let rotation = innermost { frame in frame.rotate.isEmpty ? nil : frame.rotate[min(frame.used, frame.rotate.count - 1)] } ?? 0
            for i in positions.indices { positions[i].used += 1 }

            let moves = x != nil || y != nil || (dx ?? 0) != 0 || (dy ?? 0) != 0
            if (breakBefore || moves || pieces.last?.rotation != rotation) && pieces.count < Self.maximumPieces {
                pieces.append(TextPiece(node: node, context: context, x: x, y: y, dx: dx ?? 0, dy: dy ?? 0,
                                        rotation: rotation))
                breakBefore = false
            }
            pieces[pieces.count - 1].text.append(character)
        }
    }
}

extension SVGConverter {
    private func fontName(_ context: SVGContext) -> String {
        let family = context.style["font-family"] ?? "Helvetica"
        let first = family.split(separator: ",").first.map(String.init) ?? family
        let name = first.trimmingCharacters(in: CharacterSet(charactersIn: "\"' \n\t"))
        return name.isEmpty ? "Helvetica" : name
    }

    private func fontSize(_ context: SVGContext) -> Double {
        let size = context.style["font-size"].flatMap { SVGValues.length($0, relativeTo: context.viewport.height) } ?? 12
        return size > 0 ? min(size, 10_000) : 12
    }

    private func alignment(_ context: SVGContext) -> TextAlign {
        switch context.style["text-anchor"] {
        case "middle": .center
        case "end": .right
        default: .left
        }
    }

    private func metrics(_ context: SVGContext) -> TextMetrics {
        TextMetrics(engine: textEngine, fontName: fontName(context), fontSize: fontSize(context))
    }

    /// All characters below `node`. References are not followed from here.
    private func characters(of node: SVGNode, depth: Int = 0) -> String {
        guard depth < 32 else { return "" }
        return node.contents.map {
            switch $0 {
            case .text(let s): s
            case .node(let n): characters(of: n, depth: depth + 1)
            }
        }.joined()
    }

    private mutating func collect(_ node: SVGNode, in context: SVGContext, into collector: inout TextCollector) throws {
        func list(_ key: String, _ bound: Double) -> [Double] {
            guard let source = node[key] else { return [] }
            return source.split(whereSeparator: { $0 == "," || $0.isWhitespace }).prefix(TextCollector.maximumPieces)
                .map { SVGValues.length(String($0), relativeTo: bound) ?? 0 }
        }
        collector.positions.append(Positions(
            x: list("x", context.viewport.width), y: list("y", context.viewport.height),
            dx: list("dx", context.viewport.width), dy: list("dy", context.viewport.height),
            rotate: list("rotate", 1)))
        defer {
            collector.positions.removeLast()
            collector.breakBefore = true
        }
        collector.breakBefore = true

        for content in node.contents {
            switch content {
            case .text(let string):
                collector.append(string, node: node, context: context)
            case .node(let child):
                guard child.name == "tspan" || child.name == "a" || child.name == "tref",
                      child["display"] != "none", var inner = self.context(for: child, in: context) else { continue }
                // Transforms are not allowed on spans.
                inner.transform = context.transform
                try enter(child, depth: inner.depth)
                defer { leave(child) }
                if child.name == "tref" {
                    if collector.count < TextCollector.maximumCharacters, let source = target(child.linkedID) {
                        let string = characters(of: source)
                        try spend(string.utf8.count)
                        collector.breakBefore = true
                        collector.append(string, node: child, context: inner)
                    }
                } else {
                    try collect(child, in: inner, into: &collector)
                }
            }
        }
    }

    mutating func text(_ node: SVGNode, in context: SVGContext) throws -> [Element] {
        if let textPath = node.children.first(where: { $0.name == "textPath" }) {
            if let elements = try textOnPath(node, textPath, in: context) { return elements }
        } else if let string = node["inkpad:text"] {
            return try inkpadText(node, string, in: context)
        }
        return try plainText(node, in: context)
    }

    /// Text written by LibrePath carries its string and box width.
    private mutating func inkpadText(_ node: SVGNode, _ string: String, in context: SVGContext) throws -> [Element] {
        try spendLayout(string)
        func value(_ key: String, _ bound: Double) -> Double? { node[key].flatMap { SVGValues.length($0, relativeTo: bound) } }
        let x = value("x", context.viewport.width) ?? 0
        let y = value("y", context.viewport.height) ?? 0
        let width = value("inkpad:width", context.viewport.width) ?? context.viewport.width
        let transform = Transform.translation(x, y).concatenating(context.transform)
        let box = TextBox(text: string, fontName: fontName(context), fontSize: fontSize(context),
                          alignment: alignment(context), width: max(0, width), transform: transform)
        let size = textEngine.layout(TextBox(text: string, fontName: box.fontName, fontSize: box.fontSize,
                                             alignment: box.alignment, width: box.width)).naturalSize
        var style = paint(node, in: context, bounds: Rect(x: x, y: y, width: size.width, height: size.height),
                          strokeScale: context.scale)
        addArrows(from: node, to: &style.stroke)
        return [Self.element(.text(box, style), paintedEffects(of: node, in: context))]
    }

    private mutating func plainText(_ node: SVGNode, in context: SVGContext) throws -> [Element] {
        var collector = TextCollector()
        try collect(node, in: context, into: &collector)
        var pieces = collector.pieces
        // Trailing space of the whole element is not drawn.
        if let last = pieces.indices.last, pieces[last].context.style["xml:space"] != "preserve" {
            while pieces[last].text.hasSuffix(" ") { pieces[last].text.removeLast() }
        }

        var elements: [Element] = []
        var pen = Vec2.zero
        var start = 0
        while start < pieces.count {
            // Pieces up to the next absolute position are anchored together.
            var end = start + 1
            while end < pieces.count, pieces[end].x == nil, pieces[end].y == nil { end += 1 }
            let chunk = pieces[start..<end]
            for piece in chunk { try spendLayout(piece.text) }
            let advances = chunk.map { metrics($0.context).advance(of: $0.text) }
            let total = advances.reduce(0, +) + chunk.dropFirst().reduce(0) { $0 + $1.dx }
            let anchor = alignment(chunk[chunk.startIndex].context)

            pen = Vec2(chunk[chunk.startIndex].x ?? pen.x, chunk[chunk.startIndex].y ?? pen.y)
            if chunk.count > 1 {
                switch anchor {
                case .left: break
                case .center: pen.x -= total / 2
                case .right: pen.x -= total
                }
            }
            for (offset, piece) in chunk.enumerated() {
                pen += Vec2(piece.dx, piece.dy)
                let advance = advances[offset]
                if !piece.text.allSatisfy(\.isWhitespace) {
                    let align: TextAlign = chunk.count == 1 ? anchor : .left
                    elements.append(textElement(piece, at: pen, advance: advance, alignment: align))
                }
                let lead = chunk.count > 1 ? 1.0 : anchor == .left ? 1 : anchor == .center ? 0.5 : 0
                pen.x += advance * lead
            }
            start = end
        }

        let effects = effects(of: node, in: context)
        return Self.wrap(elements, effects)
    }

    private mutating func textElement(_ piece: TextPiece, at pen: Vec2, advance: Double, alignment: TextAlign) -> Element {
        let context = piece.context
        let metrics = metrics(context)
        var width = advance + 1
        if let source = piece.node["textLength"], let length = SVGValues.length(source, relativeTo: context.viewport.width),
           length > 0 {
            width = max(width, length)
        }
        width = max(TextBox.minimumWidth, width)
        let shift: Double = switch alignment {
        case .left: 0
        case .center: width / 2
        case .right: width
        }
        let transform = Transform.translation(-shift, -metrics.ascent)
            .concatenating(.rotation(piece.rotation * Double.pi / 180))
            .concatenating(.translation(pen))
            .concatenating(context.transform)
        let box = TextBox(text: piece.text, fontName: metrics.fontName, fontSize: metrics.fontSize, alignment: alignment,
                          width: width, transform: transform)
        let style = paint(piece.node, in: context,
                          bounds: Rect(x: pen.x - shift, y: pen.y - metrics.ascent, width: width, height: metrics.fontSize * 1.2),
                          strokeScale: context.scale)
        // The text element's own effects are applied around all pieces.
        var effects = piece.node.name == "text" ? SVGEffects() : effects(of: piece.node, in: context)
        let visibility = context.style["visibility"]
        if visibility == "hidden" || visibility == "collapse" { effects.opacity = 0 }
        return Self.element(.text(box, style), effects)
    }

    private mutating func textOnPath(_ node: SVGNode, _ textPath: SVGNode, in context: SVGContext) throws -> [Element]? {
        guard var inner = self.context(for: textPath, in: context) else { return nil }
        inner.transform = context.transform
        try enter(textPath, depth: inner.depth)
        defer { leave(textPath) }
        // Only shapes can be followed, which also keeps references from recursing.
        let shapes: Set = ["path", "rect", "circle", "ellipse", "line", "polyline", "polygon"]
        guard let source = target(textPath.linkedID), shapes.contains(source.name) else {
            warn("Text path does not refer to a usable path")
            return nil
        }
        var bare = context
        bare.style["fill"] = "none"
        bare.style["stroke"] = "none"
        guard let path = try convert(source, in: bare).first?.contours.first, path.nodes.count > 1 else {
            warn("Text path does not refer to a usable path")
            return nil
        }

        var string = textPath["inkpad:text"] ?? ""
        if textPath["inkpad:text"] == nil {
            var collector = TextCollector()
            try collect(textPath, in: inner, into: &collector)
            string = collector.pieces.map(\.text).joined()
            if inner.style["xml:space"] != "preserve" {
                while string.hasSuffix(" ") { string.removeLast() }
            }
        }
        guard !string.isEmpty else { return [] }
        try spendLayout(string)

        let scale = context.scale > 0 ? context.scale : 1
        var offset = 0.0
        if let value = textPath["startOffset"] {
            if value.hasSuffix("%") {
                offset = SVGValues.length(value, relativeTo: path.length) ?? 0
            } else {
                offset = (SVGValues.length(value, relativeTo: context.viewport.width) ?? 0) * scale
            }
        }
        let metrics = metrics(inner)
        switch alignment(inner) {
        case .left: break
        case .center: offset -= metrics.advance(of: string) * scale / 2
        case .right: offset -= metrics.advance(of: string) * scale
        }
        let run = TextRun(text: string, fontName: metrics.fontName, fontSize: metrics.fontSize, startOffset: offset,
                          transform: context.transform)
        let local = context.transform.inverted().flatMap { inverse in path.transformed(inverse).bounds }
        var style = paint(textPath, in: inner, bounds: local, strokeScale: scale)
        addArrows(from: node, to: &style.stroke)

        var effects = paintedEffects(of: node, in: context)
        effects.opacity *= opacity(textPath["opacity"])
        return [Self.element(.textOnPath(path, run, style), effects)]
    }
}
