import CoreGraphics
import Foundation
import InkCoreGraphics
import InkFiles
import InkModel

/// Renders any document LibrePath can open to PNG, JPEG, PDF, SVG or `.librepath`.
func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("librepath-render: \(message)\n".utf8))
    exit(1)
}

var arguments = Array(CommandLine.arguments.dropFirst())
var scale = 1.0
if let index = arguments.firstIndex(of: "--scale") {
    guard index + 1 < arguments.count, let value = Double(arguments[index + 1]), value > 0 else {
        fail("--scale needs a positive number")
    }
    scale = value
    arguments.removeSubrange(index...index + 1)
}
guard arguments.count == 2 else {
    fail("usage: librepath-render [--scale n] <document> <output.png|jpg|pdf|svg|svgz|librepath>")
}

let input = URL(filePath: arguments[0])
let output = URL(filePath: arguments[1])
do {
    let drawing = try DocumentFiles.read(Data(contentsOf: input))
    let exporter = DrawingExporter()
    let data: Data = switch output.pathExtension.lowercased() {
    case "png": try exporter.png(drawing, scale: scale)
    case "jpg", "jpeg": try exporter.jpeg(drawing, scale: scale)
    case "pdf": try exporter.pdf(drawing)
    case "svg": try DocumentFiles.svg(drawing)
    case "svgz": try DocumentFiles.svg(drawing, compressed: true)
    case "librepath": try DocumentFiles.write(drawing)
    default: fail("cannot write .\(output.pathExtension) files")
    }
    try data.write(to: output, options: .atomic)
} catch {
    fail("\(input.lastPathComponent): \(error)")
}
