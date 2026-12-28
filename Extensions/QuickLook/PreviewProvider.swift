import Foundation
import InkCoreGraphics
import InkFiles
import UniformTypeIdentifiers
#if os(macOS)
import QuickLookUI
#else
import QuickLook
#endif

/// The full-size preview of a drawing, as vector PDF.
final class PreviewProvider: QLPreviewProvider, QLPreviewingController {
    func providePreview(for request: QLFilePreviewRequest) async throws -> QLPreviewReply {
        let drawing = try DocumentFiles.read(Data(contentsOf: request.fileURL))
        let size = CGSize(width: drawing.size.width, height: drawing.size.height)
        return QLPreviewReply(dataOfContentType: .pdf, contentSize: size) { _ in
            try DrawingExporter().pdf(drawing)
        }
    }
}
