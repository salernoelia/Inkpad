import Foundation
import InkGeometry
import InkModel
import InkTrace

/// An image being turned into shapes. Working them out takes a moment and happens elsewhere; whoever
/// does it asks for `options` and hands the result to `showTrace`.
public struct TraceSession: Equatable, Sendable {
    public let element: ElementID
    public let image: ImageID
    public internal(set) var options = TraceOptions()
    /// Leaves the image under the shapes instead of replacing it.
    public internal(set) var keepsImage = false
    /// Marks the points of the shapes to come.
    public internal(set) var showsPoints = true
    /// Shows the image as it was, to compare.
    public internal(set) var compares = false
    public internal(set) var result: TraceResult?
    /// The options the result was made with.
    public internal(set) var shown: TraceOptions?

    /// Whether the shapes on the canvas are not yet those asked for.
    public var isBusy: Bool { shown != options }
    /// More anchors than make a drawing pleasant to work with.
    public var isHeavy: Bool { (result?.anchorCount ?? 0) > 20_000 }
}

extension Editor {
    private var traceable: (id: ElementID, image: ImageID)? {
        guard selection.count == 1, selection.nodes.isEmpty, let element = selectedElements.first,
              case .image(let image, _) = element.content, drawing.images[image] != nil else { return nil }
        return (element.id, image)
    }

    var canTrace: Bool { traceable != nil }

    public func beginTraceSession() {
        guard traceSession == nil, let target = traceable else { return }
        finishPenPath()
        cancelGesture()
        traceSession = TraceSession(element: target.id, image: target.image)
        hovered = Hover()
        refreshTracePreview()
    }

    public func setTrace(_ options: TraceOptions) {
        guard traceSession != nil, traceSession?.options != options else { return }
        traceSession?.options = options
        publishToolState()
    }

    public func setTrace(keepsImage: Bool? = nil, compares: Bool? = nil, showsPoints: Bool? = nil) {
        guard traceSession != nil else { return }
        if let showsPoints { traceSession?.showsPoints = showsPoints }
        if let keepsImage { traceSession?.keepsImage = keepsImage }
        if let compares { traceSession?.compares = compares }
        refreshTracePreview()
    }

    /// Takes the shapes made with `options`, or nil when there were none to find.
    public func showTrace(_ result: TraceResult?, for options: TraceOptions) {
        guard traceSession != nil else { return }
        traceSession?.result = result
        traceSession?.shown = options
        refreshTracePreview()
    }

    /// Ends the session. Doing something else keeps the shapes, as its tick does.
    public func finishTraceSession(apply: Bool = true) {
        guard let session = traceSession else { return }
        traceSession = nil
        traceOutlines = []
        cancelGesture()
        var change = ChangeSet()
        change.dirty = previewBounds()
        change.selectionChanged = true
        change.toolStateChanged = true
        preview = Preview()
        if apply, let image = drawing.find(session.element), let shapes = traced(session, image) {
            liveShape = nil
            edit("Trace Image") {
                let new = drawing.assigningNewIDs(to: shapes)
                if let position = drawing.position(of: image.id) {
                    if session.keepsImage {
                        drawing.layers[position.layer].elements.insert(new, at: position.index + 1)
                    } else {
                        drawing.layers[position.layer].elements[position.index] = new
                    }
                } else {
                    // Inside a group.
                    drawing.modify(image.id) {
                        $0 = session.keepsImage
                            ? Element(content: .group([$0, new])) : new
                    }
                }
                selection = Selection(elements: drawing.position(of: new.id) != nil ? [new.id] : [])
            }
        }
        notify(change)
    }

    /// The shapes where the image is, one for each colour.
    private func traced(_ session: TraceSession, _ image: Element) -> Element? {
        guard let result = session.result, case .image(let id, let transform) = image.content,
              let size = drawing.images[id]?.pixelSize, result.size.width > 0, result.size.height > 0 else { return nil }
        let place = Transform.scale(size.width / result.size.width, size.height / result.size.height)
            .concatenating(transform)
        let shapes = result.layers.map { layer -> Element in
            let color = InkColor(red: layer.color.red, green: layer.color.green, blue: layer.color.blue)
            let style = Style(fill: .color(color), fillRule: .nonZero)
            let contours = layer.contours.map { $0.transformed(place) }
            return Element(content: contours.count == 1 ? .path(contours[0], style) : .compoundPath(contours, style))
        }
        var group = image
        group.content = .group(shapes)
        return group
    }

    /// Drops a session whose image is gone.
    func sanitizeTraceSession() {
        guard let session = traceSession else { return }
        if case .image(session.image, _)? = drawing.find(session.element)?.content {
            refreshTracePreview()
        } else {
            traceSession = nil
            traceOutlines = []
            preview = Preview()
        }
    }

    func refreshTracePreview() {
        guard let session = traceSession else { return }
        var change = ChangeSet()
        change.dirty = previewBounds()
        var next = Preview()
        traceOutlines = []
        if !session.compares, let image = drawing.find(session.element), let shapes = traced(session, image),
           let topID = drawing.topLevelID(of: session.element), var top = drawing.element(topID) {
            top.modify(session.element) {
                if session.keepsImage {
                    var shapes = shapes
                    shapes.id = Element(content: .group([])).id
                    let image = $0
                    $0 = Element(id: image.id, content: .group([Self.renamed(image), shapes]))
                } else {
                    $0 = shapes
                }
            }
            next.replacements[topID] = top
            if session.showsPoints { traceOutlines = shapes.children?.flatMap(\.contours) ?? [] }
        }
        preview = next
        change.dirty = Rect.union(change.dirty, previewBounds())
        change.selectionChanged = true
        change.toolStateChanged = true
        notify(change)
    }

    private static func renamed(_ element: Element) -> Element {
        var element = element
        element.id = Element(content: .group([])).id
        return element
    }
}
