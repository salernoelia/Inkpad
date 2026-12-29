import Foundation
import InkGeometry
import InkModel

/// Line and advance measurements derived from a `TextLayoutEngine`, which only
/// reports glyph outlines and the size of the whole box.
struct TextMetrics {
    let engine: any TextLayoutEngine
    let fontName: String
    let fontSize: Double

    private static let unbounded = 1e6
    /// A glyph with a flat bottom and straight sides, used as a ruler.
    private static let ruler = "H"

    private func layout(_ text: String, width: Double = TextMetrics.unbounded) -> TextLayout {
        engine.layout(TextBox(text: text, fontName: fontName, fontSize: fontSize, alignment: .left, width: width))
    }

    /// Distance from the top of a text box to the first baseline.
    var ascent: Double {
        layout(Self.ruler).glyphBounds?.maxY ?? fontSize * 0.8
    }

    /// How far `text` moves the pen, including trailing spaces.
    func advance(of text: String) -> Double {
        guard !text.isEmpty else { return 0 }
        let line = text.replacingOccurrences(of: "\n", with: " ")
        guard let marked = layout(line + Self.ruler).glyphBounds?.maxX,
              let ruler = layout(Self.ruler).glyphBounds?.maxX else { return 0 }
        return max(0, marked - ruler)
    }

    struct Line {
        var text: String
        var baseline: Double
    }

    /// The lines `box` wraps into, found by asking the engine whether each
    /// further word still fits on the current line.
    func lines(of box: TextBox) -> [Line] {
        let oneLine = layout(Self.ruler).naturalSize.height
        var lineHeight = layout(Self.ruler + "\n" + Self.ruler).naturalSize.height - oneLine
        if !(lineHeight > 0) { lineHeight = fontSize * 1.2 }
        let firstBaseline = ascent

        func fits(_ text: String) -> Bool {
            var trimmed = Substring(text)
            while trimmed.last == " " || trimmed.last == "\t" { trimmed = trimmed.dropLast() }
            return layout(String(trimmed), width: box.width).naturalSize.height <= oneLine + lineHeight * 0.5
        }

        var lines: [String] = []
        for paragraph in box.text.split(separator: "\n", omittingEmptySubsequences: false) {
            // Words keep the spaces that follow them.
            var words: [String] = []
            var word = ""
            var trailing = false
            for character in paragraph {
                let isSpace = character == " " || character == "\t"
                if trailing, !isSpace {
                    words.append(word)
                    word = ""
                }
                trailing = isSpace
                word.append(character)
            }
            if !word.isEmpty { words.append(word) }

            // How many of `parts`, from `start`, can be added to `prefix`. Searches
            // by doubling, so long paragraphs need few layouts per line.
            func count(_ parts: [String], from start: Int, after prefix: String) -> Int {
                func joinedFits(_ n: Int) -> Bool { fits(prefix + parts[start..<start + n].joined()) }
                let available = parts.count - start
                var low = 0
                var high = available + 1
                var step = 1
                while low < available, high > available {
                    let n = min(low + step, available)
                    if joinedFits(n) {
                        low = n
                        step *= 2
                    } else {
                        high = n
                    }
                }
                while high <= available, high - low > 1 {
                    let middle = (low + high) / 2
                    if joinedFits(middle) { low = middle } else { high = middle }
                }
                return low
            }

            var current = ""
            var i = 0
            while i < words.count {
                let n = count(words, from: i, after: current)
                if n > 0 {
                    current += words[i..<i + n].joined()
                    i += n
                    if i < words.count {
                        lines.append(current)
                        current = ""
                    }
                } else if !current.isEmpty {
                    lines.append(current)
                    current = ""
                } else {
                    // A word wider than the box breaks between characters.
                    let characters = words[i].map(String.init)
                    var j = 0
                    while j < characters.count {
                        // Always take at least one, however narrow the box.
                        let taken = max(1, count(characters, from: j, after: ""))
                        current = characters[j..<j + taken].joined()
                        j += taken
                        if j < characters.count { lines.append(current) }
                    }
                    i += 1
                }
            }
            lines.append(current)
        }
        return lines.enumerated().map { Line(text: $1, baseline: firstBaseline + Double($0) * lineHeight) }
    }
}
