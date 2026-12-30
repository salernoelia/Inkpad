import Foundation

/// A small ordered XML tree for writing. Attribute order is kept so that the
/// same drawing always produces the same bytes.
final class XMLNode {
    let name: String
    private(set) var attributes: [(name: String, value: String)] = []
    var children: [XMLNode] = []
    var text: String?

    init(_ name: String, _ attributes: KeyValuePairs<String, String> = [:]) {
        self.name = name
        for (key, value) in attributes { self[key] = value }
    }

    subscript(_ name: String) -> String? {
        get { attributes.first { $0.name == name }?.value }
        set {
            if let index = attributes.firstIndex(where: { $0.name == name }) {
                if let newValue { attributes[index].value = newValue } else { attributes.remove(at: index) }
            } else if let newValue {
                attributes.append((name, newValue))
            }
        }
    }

    func add(_ child: XMLNode) { children.append(child) }

    /// Escapes markup and whitespace that attribute normalisation would lose,
    /// and drops characters XML 1.0 cannot carry at all.
    static func escape(_ string: String, attribute: Bool) -> String {
        var result = ""
        result.reserveCapacity(string.utf8.count)
        for scalar in string.unicodeScalars {
            switch scalar {
            case "&": result += "&amp;"
            case "<": result += "&lt;"
            case ">": result += "&gt;"
            case "\"": result += "&quot;"
            case "\n": result += attribute ? "&#xA;" : "\n"
            case "\t": result += attribute ? "&#x9;" : "\t"
            case "\r": result += "&#xD;"
            default:
                if scalar.value < 0x20 || scalar.value == 0xFFFE || scalar.value == 0xFFFF { continue }
                result.unicodeScalars.append(scalar)
            }
        }
        return result
    }

    /// Whether `escape` would leave the text as it is. The characters starting with
    /// the byte 0xEF include the two characters XML cannot carry, so it is left to `escape`.
    private static func isPlain(_ bytes: UnsafeBufferPointer<UInt8>, attribute: Bool) -> Bool {
        for byte in bytes {
            if byte < 0x20 {
                if attribute || (byte != 0x0A && byte != 0x09) { return false }
            } else if byte == UInt8(ascii: "&") || byte == UInt8(ascii: "<") || byte == UInt8(ascii: ">")
                        || byte == UInt8(ascii: "\"") || byte == 0xEF {
                return false
            }
        }
        return true
    }

    /// Appends the escaped text. Path data is long and needs no escaping, so it
    /// is copied as it is.
    static func appendEscaped(_ string: String, attribute: Bool, to output: inout [UInt8]) {
        var string = string
        let copied = string.withUTF8 { bytes in
            guard isPlain(bytes, attribute: attribute) else { return false }
            output.append(contentsOf: bytes)
            return true
        }
        if !copied { output.append(contentsOf: escape(string, attribute: attribute).utf8) }
    }

    /// About how many bytes `write` produces, to reserve them at once.
    var approximateSize: Int {
        var size = name.utf8.count * 2 + 6 + (text?.utf8.count ?? 0)
        for (key, value) in attributes { size += key.utf8.count + value.utf8.count + 4 }
        for child in children { size += child.approximateSize + 1 }
        return size
    }

    /// Text content is written without added whitespace, so that it survives.
    func write(into output: inout [UInt8]) {
        output.append(UInt8(ascii: "<"))
        output.append(contentsOf: name.utf8)
        for (key, value) in attributes {
            output.append(UInt8(ascii: " "))
            output.append(contentsOf: key.utf8)
            output.append(contentsOf: "=\"".utf8)
            Self.appendEscaped(value, attribute: true, to: &output)
            output.append(UInt8(ascii: "\""))
        }
        if let text {
            output.append(UInt8(ascii: ">"))
            Self.appendEscaped(text, attribute: false, to: &output)
            for child in children { child.write(into: &output) }
        } else if children.isEmpty {
            output.append(contentsOf: "/>".utf8)
            return
        } else {
            output.append(UInt8(ascii: ">"))
            // Line breaks are only safe where whitespace is not content.
            let preformatted = name == "text" || name == "textPath"
            if !preformatted { output.append(UInt8(ascii: "\n")) }
            for child in children {
                child.write(into: &output)
                if !preformatted { output.append(UInt8(ascii: "\n")) }
            }
        }
        output.append(contentsOf: "</".utf8)
        output.append(contentsOf: name.utf8)
        output.append(UInt8(ascii: ">"))
    }
}
