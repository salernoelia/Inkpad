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

    /// Text content is written without added whitespace, so that it survives.
    func write(into output: inout String) {
        output += "<"
        output += name
        for (key, value) in attributes {
            output += " "
            output += key
            output += "=\""
            output += Self.escape(value, attribute: true)
            output += "\""
        }
        if let text {
            output += ">"
            output += Self.escape(text, attribute: false)
            for child in children { child.write(into: &output) }
        } else if children.isEmpty {
            output += "/>"
            return
        } else {
            output += ">"
            // Line breaks are only safe where whitespace is not content.
            let preformatted = name == "text" || name == "textPath"
            if !preformatted { output += "\n" }
            for child in children {
                child.write(into: &output)
                if !preformatted { output += "\n" }
            }
        }
        output += "</"
        output += name
        output += ">"
    }
}
