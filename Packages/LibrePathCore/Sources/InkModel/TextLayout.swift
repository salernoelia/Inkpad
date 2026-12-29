import Foundation
import InkGeometry
import Synchronization

/// Laid-out text reduced to geometry, in document space.
public struct TextLayout: Hashable, Sendable {
    /// Contours of each glyph.
    public var glyphs: [[PathData]]
    /// Untransformed size of a text box; zero for text on a path.
    public var naturalSize: Size2
    public var glyphBounds: Rect?
    /// True when some text did not fit.
    public var overflow: Bool

    public init(glyphs: [[PathData]], naturalSize: Size2 = .zero, glyphBounds: Rect? = nil, overflow: Bool = false) {
        self.glyphs = glyphs
        self.naturalSize = naturalSize
        self.glyphBounds = glyphBounds ?? Rect.union(glyphs.flatMap { $0.map(\.bounds) })
        self.overflow = overflow
    }

    public var contours: [PathData] { glyphs.flatMap { $0 } }
}

/// Font access is platform specific; the core only needs the resulting outlines.
public protocol TextLayoutEngine: Sendable {
    func layout(_ box: TextBox) -> TextLayout
    func layout(_ run: TextRun, along path: PathData) -> TextLayout
}

extension TextLayoutEngine {
    /// Distance from one line of the box to the next, as this engine sets it.
    public func linePitch(of box: TextBox) -> Double {
        var probe = box
        probe.width = max(box.width, box.fontSize * 4)
        probe.text = "x"
        let one = layout(probe).naturalSize.height
        probe.text = "x\nx"
        let pitch = layout(probe).naturalSize.height - one
        return pitch > 0 ? pitch : box.fontSize * 1.2
    }
}

/// Draws each character as a box. Used where no font engine exists, such as
/// headless tests of editing behaviour.
public struct PlaceholderTextLayoutEngine: TextLayoutEngine {
    public init() {}

    public func layout(_ box: TextBox) -> TextLayout {
        let advance = box.fontSize * 0.6
        let lineHeight = box.fontSize * 1.2
        let perLine = max(1, Int(box.width / max(advance, 0.001)))
        var glyphs: [[PathData]] = []
        var line = 0
        var column = 0
        for character in box.text {
            if character == "\n" {
                line += 1
                column = 0
                continue
            }
            if column >= perLine {
                line += 1
                column = 0
            }
            if !character.isWhitespace {
                let rect = Rect(x: Double(column) * advance + 1, y: Double(line) * lineHeight + 1,
                                width: advance - 2, height: box.fontSize * 0.8)
                glyphs.append([PathData.rectangle(rect).transformed(box.transform)])
            }
            column += 1
        }
        return TextLayout(glyphs: glyphs, naturalSize: Size2(box.width, Double(line + 1) * lineHeight))
    }

    public func layout(_ run: TextRun, along path: PathData) -> TextLayout {
        let advance = run.fontSize * 0.6
        var distance = run.startOffset
        var glyphs: [[PathData]] = []
        let segments = path.segments
        let total = segments.reduce(0) { $0 + $1.length }
        for character in run.text {
            if distance + advance > total { return TextLayout(glyphs: glyphs, overflow: true) }
            var remaining = distance + advance / 2
            for segment in segments {
                let length = segment.length
                if remaining <= length {
                    let t = segment.parameter(atDistance: remaining)
                    let transform = Transform.rotation(segment.tangent(at: t).angle)
                        .concatenating(.translation(segment.point(at: t)))
                    if !character.isWhitespace {
                        let rect = Rect(x: -advance / 2 + 1, y: -run.fontSize * 0.8, width: advance - 2, height: run.fontSize * 0.8)
                        glyphs.append([PathData.rectangle(rect).transformed(transform)])
                    }
                    break
                }
                remaining -= length
            }
            distance += advance
        }
        return TextLayout(glyphs: glyphs)
    }
}

/// Memoises layouts. Layout is pure, so entries never go stale.
public final class CachingTextLayoutEngine: TextLayoutEngine {
    private struct PathKey: Hashable {
        var run: TextRun
        var path: PathData
    }

    private struct Storage {
        var boxes: [TextBox: TextLayout] = [:]
        var paths: [PathKey: TextLayout] = [:]
    }

    private let base: any TextLayoutEngine
    private let storage = Mutex(Storage())
    private let limit: Int

    public init(_ base: any TextLayoutEngine, limit: Int = 512) {
        self.base = base
        self.limit = limit
    }

    public func layout(_ box: TextBox) -> TextLayout {
        if let hit = storage.withLock({ $0.boxes[box] }) { return hit }
        let result = base.layout(box)
        storage.withLock {
            if $0.boxes.count >= limit { $0.boxes.removeAll() }
            $0.boxes[box] = result
        }
        return result
    }

    public func layout(_ run: TextRun, along path: PathData) -> TextLayout {
        let key = PathKey(run: run, path: path)
        if let hit = storage.withLock({ $0.paths[key] }) { return hit }
        let result = base.layout(run, along: path)
        storage.withLock {
            if $0.paths.count >= limit { $0.paths.removeAll() }
            $0.paths[key] = result
        }
        return result
    }

    /// Drop everything, for instance after fonts are installed.
    public func invalidate() {
        storage.withLock { $0 = Storage() }
    }
}
