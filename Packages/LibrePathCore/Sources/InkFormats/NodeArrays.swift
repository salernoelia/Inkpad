import Foundation
import InkGeometry

// Path nodes make up almost all of a large document, and Foundation's coders
// build a keyed container for every node and point. Their arrays are therefore
// written and read here, byte for byte as the coders would, while everything
// around them still goes through JSONEncoder and JSONDecoder.

/// A path as a record stores it. Without a collector or table in the coder's
/// `userInfo` it codes exactly like `PathData`.
struct WirePath: Codable {
    var path: PathData

    init(_ path: PathData) { self.path = path }

    private enum CodingKeys: String, CodingKey {
        case nodes, closed
    }

    init(from decoder: any Decoder) throws {
        guard let table = decoder.userInfo[NodeTable.key] as? NodeTable else {
            path = try PathData(from: decoder)
            return
        }
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let nodes: [BezierNode]
        if let reference = try? container.decode(String.self, forKey: .nodes), let found = table.nodes(for: reference) {
            nodes = found
        } else {
            nodes = try container.decode([BezierNode].self, forKey: .nodes)
        }
        path = PathData(nodes: nodes, closed: try container.decode(Bool.self, forKey: .closed))
    }

    func encode(to encoder: any Encoder) throws {
        guard let collector = encoder.userInfo[NodeCollector.key] as? NodeCollector else {
            try path.encode(to: encoder)
            return
        }
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(collector.placeholder(for: path.nodes), forKey: .nodes)
        try container.encode(path.closed, forKey: .closed)
    }
}

/// Node arrays already parsed, for the decoder to pick up by reference.
private struct NodeTable: Sendable {
    static let key = CodingUserInfoKey(rawValue: "librepath.nodeTable")!

    /// Random, so that no document can name an entry itself.
    var prefix: String
    var arrays: [[BezierNode]]

    func nodes(for reference: String) -> [BezierNode]? {
        guard reference.hasPrefix(prefix), let index = Int(reference.dropFirst(prefix.count)),
              arrays.indices.contains(index) else { return nil }
        return arrays[index]
    }
}

/// Node arrays set aside while encoding. Used by one encoder on one thread.
private final class NodeCollector: @unchecked Sendable {
    static let key = CodingUserInfoKey(rawValue: "librepath.nodeCollector")!

    /// Random, so that no text in the drawing can be mistaken for a placeholder.
    let prefix = NodeArrays.randomPrefix()
    var arrays: [[BezierNode]] = []

    func placeholder(for nodes: [BezierNode]) -> String {
        arrays.append(nodes)
        return prefix + String(arrays.count - 1)
    }
}

enum NodeArrays {
    fileprivate static func randomPrefix() -> String { "~nodes-\(UInt64.random(in: .min ... .max))-" }

    // MARK: Reading

    /// Decodes a document whose node arrays are all in the shape this app
    /// writes. Returns nil for anything else, including input that is invalid or
    /// too deep, so that the caller can read it the ordinary way and report the
    /// ordinary errors.
    static func decode<T: Decodable>(_ type: T.Type, from data: Data) -> T? {
        guard let reduced = reduce(data) else { return nil }
        return try? reduced.decoder.decode(type, from: reduced.json)
    }

    /// `data` with every node array replaced by a reference, and the decoder that
    /// resolves them.
    static func reduce(_ data: Data) -> (json: Data, decoder: JSONDecoder)? {
        let prefix = randomPrefix()
        let result: (Data, [[BezierNode]])? = data.withUnsafeBytes { raw in
            let bytes = raw.bindMemory(to: UInt8.self)
            // JSONDecoder also accepts UTF-16 and UTF-32, which are left to it.
            guard bytes.count > 2, bytes[0] == UInt8(ascii: "{"), bytes[1] == UInt8(ascii: "\""),
                  let spans = arraySpans(bytes), let arrays = parse(spans, in: bytes) else { return nil }
            var json = Data()
            var copied = 0
            for (index, span) in spans.enumerated() {
                json.append(contentsOf: bytes[copied..<span.lowerBound])
                json.append(contentsOf: "\"\(prefix)\(index)\"".utf8)
                copied = span.upperBound
            }
            json.append(contentsOf: bytes[copied...])
            return (json, arrays)
        }
        guard let (json, arrays) = result else { return nil }
        let decoder = ArchiveJSON.decoder()
        decoder.userInfo[NodeTable.key] = NodeTable(prefix: prefix, arrays: arrays)
        return (json, decoder)
    }

    /// Where the values of the `nodes` keys are, from `[` to the first `]`, which
    /// is where an array of nodes ends. Also applies `ArchiveJSON.isTooDeep`'s
    /// limit, counting the levels inside the arrays that are skipped.
    private static func arraySpans(_ bytes: UnsafeBufferPointer<UInt8>) -> [Range<Int>]? {
        var spans: [Range<Int>] = []
        var depth = 0
        var i = 0
        let count = bytes.count
        while i < count {
            switch bytes[i] {
            case UInt8(ascii: "\""):
                var end = i + 1
                while end < count, bytes[end] != UInt8(ascii: "\"") {
                    end += bytes[end] == UInt8(ascii: "\\") ? 2 : 1
                }
                guard end < count else { return nil }
                if end - i == 6, end + 2 < count, bytes[end + 1] == UInt8(ascii: ":"), bytes[end + 2] == UInt8(ascii: "["),
                   bytes[i + 1] == UInt8(ascii: "n"), bytes[i + 2] == UInt8(ascii: "o"), bytes[i + 3] == UInt8(ascii: "d"),
                   bytes[i + 4] == UInt8(ascii: "e"), bytes[i + 5] == UInt8(ascii: "s") {
                    let open = end + 2
                    var close = open + 1
                    while close < count, bytes[close] != UInt8(ascii: "]") { close += 1 }
                    // The array, then each node, then each point.
                    let levels = close == open + 1 ? 1 : 3
                    guard close < count, depth + levels <= ArchiveJSON.maximumDepth else { return nil }
                    spans.append(open..<(close + 1))
                    i = close + 1
                    continue
                }
                i = end + 1
                continue
            case UInt8(ascii: "{"), UInt8(ascii: "["):
                depth += 1
                if depth > ArchiveJSON.maximumDepth { return nil }
            case UInt8(ascii: "}"), UInt8(ascii: "]"):
                depth -= 1
            default:
                break
            }
            i += 1
        }
        return spans
    }

    /// Parses the arrays on all cores. Nil if any of them is not in the exact
    /// shape, which also shows that skipping over it was not safe.
    private static func parse(_ spans: [Range<Int>], in bytes: UnsafeBufferPointer<UInt8>) -> [[BezierNode]]? {
        var arrays = [[BezierNode]](repeating: [], count: spans.count)
        var failed = [Bool](repeating: false, count: spans.count)
        arrays.withUnsafeMutableBufferPointer { results in
            failed.withUnsafeMutableBufferPointer { failures in
                nonisolated(unsafe) let results = results
                nonisolated(unsafe) let failures = failures
                nonisolated(unsafe) let bytes = bytes
                concurrently(spans.count) { index in
                    var parser = Parser(bytes: bytes, at: spans[index].lowerBound, end: spans[index].upperBound)
                    if let nodes = parser.nodes() { results[index] = nodes } else { failures[index] = true }
                }
            }
        }
        return failed.contains(true) ? nil : arrays
    }

    /// Runs `body` for every index, in batches so that small items cost little.
    private static func concurrently(_ count: Int, _ body: @Sendable (Int) -> Void) {
        let batches = min(count, 64)
        guard batches > 0 else { return }
        DispatchQueue.concurrentPerform(iterations: batches) { batch in
            for index in (count * batch / batches)..<(count * (batch + 1) / batches) { body(index) }
        }
    }

    /// Reads `[{"anchor":{"x":1,"y":2},"inPoint":{…},"outPoint":{…}},…]` without
    /// spaces and with keys in this order. Nothing at or past `end` is read.
    private struct Parser {
        let bytes: UnsafeBufferPointer<UInt8>
        var at: Int
        let end: Int

        mutating func nodes() -> [BezierNode]? {
            guard skip("[") else { return nil }
            var nodes: [BezierNode] = []
            // A node is rarely shorter than this.
            nodes.reserveCapacity((end - at) / 150 + 1)
            if skip("]") { return at == end ? nodes : nil }
            repeat {
                guard skip("{\"anchor\":"), let anchor = point(),
                      skip(",\"inPoint\":"), let inPoint = point(),
                      skip(",\"outPoint\":"), let outPoint = point(),
                      skip("}") else { return nil }
                nodes.append(BezierNode(inPoint: inPoint, anchor: anchor, outPoint: outPoint))
            } while skip(",")
            return skip("]") && at == end ? nodes : nil
        }

        private mutating func point() -> Vec2? {
            guard skip("{\"x\":"), let x = number(), skip(",\"y\":"), let y = number(), skip("}") else { return nil }
            return Vec2(x, y)
        }

        private mutating func skip(_ literal: StaticString) -> Bool {
            let length = literal.utf8CodeUnitCount
            guard end - at >= length, memcmp(bytes.baseAddress! + at, literal.utf8Start, length) == 0 else { return false }
            at += length
            return true
        }

        private var digit: UInt8? {
            guard at < end else { return nil }
            let value = bytes[at] &- UInt8(ascii: "0")
            return value < 10 ? value : nil
        }

        private mutating func number() -> Double? {
            guard at < end else { return nil }
            if bytes[at] == UInt8(ascii: "\"") {
                if skip("\"inf\"") { return .infinity }
                if skip("\"-inf\"") { return -.infinity }
                if skip("\"nan\"") { return .nan }
                return nil
            }
            let start = at
            let negative = skip("-")
            var mantissa: UInt64 = 0
            var digits = 0
            var scale = 0
            var nonzero = false
            func take(_ value: UInt8) {
                if value != 0 { nonzero = true }
                if nonzero { digits += 1 }
                if digits <= 15 { mantissa = mantissa * 10 + UInt64(value) }
                at += 1
            }
            guard let first = digit else { return nil }
            take(first)
            if first != 0 {
                while let next = digit { take(next) }
            }
            if skip(".") {
                guard digit != nil else { return nil }
                while let next = digit {
                    take(next)
                    scale += 1
                }
            }
            var exponent = false
            // Only the form this app writes, with a sign. Foundation has its own
            // ideas about some others, such as "0e5".
            if skip("e") {
                exponent = true
                guard nonzero, skip("+") || skip("-"), digit != nil else { return nil }
                while digit != nil { at += 1 }
            }
            // A delimiter must follow, or the number goes on.
            guard at < end, bytes[at] == UInt8(ascii: ",") || bytes[at] == UInt8(ascii: "}") else { return nil }

            // Both operands are exact here, so one division rounds correctly.
            if !exponent, digits <= 15, scale <= 22 {
                let value = Double(mantissa) / Self.powersOfTen[scale]
                return negative ? -value : value
            }
            // The standard library parses in the C locale and rounds correctly.
            guard let value = Double(String(decoding: bytes[start..<at], as: UTF8.self)) else { return nil }
            // Out of range values are for the decoder to judge.
            guard value.isFinite, value.isNormal || (value == 0 && !nonzero) else { return nil }
            return value
        }

        private static let powersOfTen: [Double] = (0...22).reduce(into: []) { result, _ in
            result.append((result.last ?? 0.1) * 10)
        }
    }

    // MARK: Writing

    /// The same bytes as `ArchiveJSON.encoder()` produces for `value`.
    static func encode(_ value: some Encodable) throws -> Data {
        let encoder = ArchiveJSON.encoder()
        guard formatsLikeFoundation else { return try encoder.encode(value) }
        let collector = NodeCollector()
        encoder.userInfo[NodeCollector.key] = collector
        let skeleton = try encoder.encode(value)
        if let result = splice(collector.arrays, into: skeleton, prefix: collector.prefix) { return result }
        return try ArchiveJSON.encoder().encode(value)
    }

    /// Replaces each quoted placeholder with its array.
    private static func splice(_ arrays: [[BezierNode]], into skeleton: Data, prefix: String) -> Data? {
        var texts = [[UInt8]](repeating: [], count: arrays.count)
        texts.withUnsafeMutableBufferPointer { results in
            nonisolated(unsafe) let results = results
            concurrently(arrays.count) { results[$0] = text(of: arrays[$0]) }
        }
        let marker = Array("\"\(prefix)".utf8)
        return skeleton.withUnsafeBytes { raw -> Data? in
            let bytes = raw.bindMemory(to: UInt8.self)
            var result = Data()
            result.reserveCapacity(bytes.count + texts.reduce(0) { $0 + $1.count })
            var copied = 0
            var found = 0
            var i = 0
            while i + marker.count < bytes.count {
                guard bytes[i] == marker[0], bytes[i + 1] == marker[1],
                      memcmp(bytes.baseAddress! + i, marker, marker.count) == 0 else {
                    i += 1
                    continue
                }
                var end = i + marker.count
                var index = 0
                while end < bytes.count, bytes[end] != UInt8(ascii: "\"") {
                    let digit = bytes[end] &- UInt8(ascii: "0")
                    guard digit < 10, index < arrays.count else { return nil }
                    index = index * 10 + Int(digit)
                    end += 1
                }
                guard end < bytes.count, index < texts.count else { return nil }
                result.append(contentsOf: bytes[copied..<i])
                result.append(contentsOf: texts[index])
                found += 1
                i = end + 1
                copied = i
            }
            result.append(contentsOf: bytes[copied...])
            return found == arrays.count ? result : nil
        }
    }

    static func text(of nodes: [BezierNode]) -> [UInt8] {
        var out: [UInt8] = []
        out.reserveCapacity(nodes.count * 190 + 2)
        func point(_ p: Vec2) {
            out.append(contentsOf: "{\"x\":".utf8)
            append(p.x, to: &out)
            out.append(contentsOf: ",\"y\":".utf8)
            append(p.y, to: &out)
            out.append(UInt8(ascii: "}"))
        }
        out.append(UInt8(ascii: "["))
        for (index, node) in nodes.enumerated() {
            if index > 0 { out.append(UInt8(ascii: ",")) }
            out.append(contentsOf: "{\"anchor\":".utf8)
            point(node.anchor)
            out.append(contentsOf: ",\"inPoint\":".utf8)
            point(node.inPoint)
            out.append(contentsOf: ",\"outPoint\":".utf8)
            point(node.outPoint)
            out.append(UInt8(ascii: "}"))
        }
        out.append(UInt8(ascii: "]"))
        return out
    }

    /// A number as JSONEncoder writes it: the shortest text that reads back
    /// exactly, without a trailing ".0".
    static func append(_ value: Double, to out: inout [UInt8]) {
        guard value.isFinite else {
            out.append(contentsOf: (value.isNaN ? "\"nan\"" : value > 0 ? "\"inf\"" : "\"-inf\"").utf8)
            return
        }
        if value == value.rounded(), abs(value) < 1e15 {
            if value.sign == .minus { out.append(UInt8(ascii: "-")) }
            appendDigits(UInt64(abs(value)), to: &out)
            return
        }
        var text = value.description.utf8[...]
        if text.suffix(2).elementsEqual(".0".utf8) { text = text.dropLast(2) }
        out.append(contentsOf: text)
    }

    static func appendDigits(_ value: UInt64, to out: inout [UInt8]) {
        if value >= 10 { appendDigits(value / 10, to: &out) }
        out.append(UInt8(ascii: "0") + UInt8(value % 10))
    }

    /// How Foundation prints numbers is not promised, so it is checked once and
    /// the ordinary encoder is used if it ever changes.
    static let formatsLikeFoundation: Bool = {
        let probes: [Double] = [0, -0.0, 1, -1, 120, 0.1, -2.5, .pi * 100, 1.0 / 3, 1e-4, 1e-5, -1.25e-7, 1e-300,
                                5e-324, 1e14, 1e15, 9_007_199_254_740_992, 1e16, 1.5e16, 1e21, 1e300,
                                .infinity, -.infinity, .nan]
        var expected: [UInt8] = [UInt8(ascii: "[")]
        for (index, value) in probes.enumerated() {
            if index > 0 { expected.append(UInt8(ascii: ",")) }
            append(value, to: &expected)
        }
        expected.append(UInt8(ascii: "]"))
        return (try? ArchiveJSON.encoder().encode(probes)) == Data(expected)
    }()
}
