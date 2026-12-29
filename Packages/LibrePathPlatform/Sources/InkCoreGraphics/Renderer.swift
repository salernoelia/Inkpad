import CoreGraphics
import InkGeometry
import InkModel

/// How document space maps to the device, needed for the parts of Core Graphics
/// that ignore the current transform.
public struct RenderEnvironment: Sendable {
    /// Device units per document point.
    public var scale: Double
    /// False for bitmap and PDF contexts, whose base space has y pointing up.
    public var baseIsFlipped: Bool
    /// Limits decoded image size for previews.
    public var maxImagePixel: Int
    /// Draws images from a copy close to their size on screen, so that photos
    /// stay quick. Not for output that may be enlarged later, such as PDF.
    public var fitsImagesToScale: Bool

    public init(scale: Double, baseIsFlipped: Bool = false, maxImagePixel: Int = 0,
                fitsImagesToScale: Bool = false) {
        self.scale = scale
        self.baseIsFlipped = baseIsFlipped
        self.maxImagePixel = maxImagePixel
        self.fitsImagesToScale = fitsImagesToScale
    }

    func imagePixelLimit(_ size: Size2, _ transform: Transform) -> Int {
        guard fitsImagesToScale else { return maxImagePixel }
        let longest = max(size.width, size.height)
        let needed = longest * max(hypot(transform.a, transform.b), hypot(transform.c, transform.d)) * scale
        // Powers of two, so zooming decodes only a handful of copies.
        var level = 512.0
        while level < needed, level < longest { level *= 2 }
        return level < longest ? Int(level) : 0
    }
}

/// Executes a display list into a context whose user space is document space
/// with y pointing down.
public struct DisplayListRenderer: Sendable {
    public var images: [ImageID: ImageAsset]
    public var cache: ImageCache

    public init(images: [ImageID: ImageAsset], cache: ImageCache = ImageCache()) {
        self.images = images
        self.cache = cache
    }

    public static let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!

    /// Draws the list as one composited unit, so that blend modes combine with
    /// other objects and not with whatever is behind the drawing.
    public func render(_ list: DisplayList, in ctx: CGContext, environment: RenderEnvironment, isolate: Bool = true) {
        ctx.saveGState()
        ctx.setMiterLimit(LineStyle.miterLimit)
        if isolate { ctx.beginTransparencyLayer(auxiliaryInfo: nil) }
        var groups: [Bool] = []
        for op in list.ops {
            perform(op, in: ctx, environment: environment, groups: &groups)
        }
        if isolate { ctx.endTransparencyLayer() }
        ctx.restoreGState()
    }

    private func perform(_ op: DrawOp, in ctx: CGContext, environment: RenderEnvironment, groups: inout [Bool]) {
        switch op {
        case .fill(let paths, let fill, let fillTransform, let rule):
            let path = CGPath.make(paths)
            guard !path.isEmpty else { return }
            switch fill {
            case .color(let color):
                ctx.addPath(path)
                ctx.setFillColor(color.cgColor)
                ctx.fillPath(using: rule.cgPathFillRule)
            case .gradient(let gradient):
                fillGradient(gradient, path: path, rule: rule, transform: fillTransform, in: ctx)
            case .pattern:
                // Built as `.pattern` ops, which carry their tile.
                break
            }

        case .pattern(let paths, let use, let tile, let size, let placement, let rule):
            fillPattern(use, tile: tile, size: size, placement: placement, paths: paths, rule: rule, in: ctx,
                        environment: environment)

        case .stroke(let paths, let arrows, let line):
            let path = CGPath.make(paths)
            ctx.saveGState()
            apply(line, to: ctx)
            if arrows.isEmpty {
                ctx.addPath(path)
                ctx.strokePath()
            } else {
                // Combine the outline with the arrowheads so that translucent
                // colours do not darken where they overlap.
                ctx.addPath(path)
                ctx.replacePathWithStrokedPath()
                ctx.addPath(CGPath.make(arrows))
                ctx.setFillColor(line.color.cgColor)
                ctx.fillPath()
            }
            ctx.restoreGState()

        case .image(let id, let transform):
            guard let asset = images[id] else { return }
            let limit = environment.imagePixelLimit(asset.pixelSize, transform)
            guard let image = cache.image(id, asset: asset, maxPixel: limit) else { return }
            let size = asset.pixelSize
            ctx.saveGState()
            ctx.concatenate(transform.cgAffineTransform)
            ctx.translateBy(x: 0, y: size.height)
            ctx.scaleBy(x: 1, y: -1)
            ctx.interpolationQuality = environment.fitsImagesToScale ? .medium : .high
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: size.width, height: size.height))
            ctx.restoreGState()

        case .pushClip(let paths, let rule):
            ctx.saveGState()
            ctx.addPath(CGPath.make(paths))
            ctx.clip(using: rule.cgPathFillRule)

        case .popClip:
            ctx.restoreGState()

        case .pushGroup(let opacity, let blend, let shadow, let isolated):
            ctx.saveGState()
            if opacity != 1 { ctx.setAlpha(opacity) }
            if let shadow {
                let offset = shadow.offsetVector * environment.scale
                ctx.setShadow(offset: CGSize(width: offset.x, height: environment.baseIsFlipped ? offset.y : -offset.y),
                              blur: shadow.radius * environment.scale, color: shadow.color.cgColor)
            }
            if blend != .normal { ctx.setBlendMode(blend.cgBlendMode) }
            if isolated { ctx.beginTransparencyLayer(auxiliaryInfo: nil) }
            groups.append(isolated)

        case .popGroup:
            if groups.popLast() == true { ctx.endTransparencyLayer() }
            ctx.restoreGState()

        case .outline(let paths, let glyphs):
            ctx.saveGState()
            ctx.setStrokeColor(CGColor(gray: 0, alpha: 1))
            ctx.setFillColor(CGColor(gray: 0, alpha: 1))
            ctx.setLineWidth(1 / environment.scale)
            ctx.addPath(CGPath.make(paths))
            ctx.strokePath()
            if !glyphs.isEmpty {
                ctx.addPath(CGPath.make(glyphs))
                ctx.fillPath()
            }
            ctx.restoreGState()
        }
    }

    private func apply(_ line: LineStyle, to ctx: CGContext) {
        ctx.setLineWidth(line.width)
        ctx.setLineCap(line.cap.cgLineCap)
        ctx.setLineJoin(line.join.cgLineJoin)
        ctx.setStrokeColor(line.color.cgColor)
        ctx.setLineDash(phase: 0, lengths: line.effectiveDash.map { CGFloat($0) })
    }

    /// Above this many tiles one picture of the tile is stamped instead.
    private static let vectorTileLimit = 2000
    private static let tileLimit = 40_000

    private func fillPattern(_ use: PatternFill, tile: DisplayList, size: Size2, placement: Transform,
                             paths: [PathData], rule: FillRule, in ctx: CGContext, environment: RenderEnvironment) {
        let path = CGPath.make(paths)
        guard !path.isEmpty, placement.inverted() != nil else { return }
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.addPath(path)
        ctx.clip(using: rule.cgPathFillRule)
        ctx.concatenate(placement.cgAffineTransform)
        // Only the tiles that can reach the part being drawn.
        let visible = ctx.boundingBoxOfClipPath
        guard !visible.isNull, !visible.isInfinite, !visible.isEmpty else { return }
        let range = use.cells(covering: Rect(visible), size: size)
        let count = range.columns.count.multipliedReportingOverflow(by: range.rows.count)
        guard !count.overflow, count.partialValue <= Self.tileLimit else { return }

        var inner = environment
        inner.scale *= max(hypot(placement.a, placement.b), 1e-6)
        let stamp = count.partialValue > Self.vectorTileLimit ? picture(of: tile, size: size, environment: inner) : nil
        for row in range.rows {
            for column in range.columns {
                ctx.saveGState()
                ctx.concatenate(use.cell(column: column, row: row, size: size).cgAffineTransform)
                if let stamp {
                    ctx.translateBy(x: 0, y: size.height)
                    ctx.scaleBy(x: 1, y: -1)
                    ctx.draw(stamp, in: CGRect(x: 0, y: 0, width: size.width, height: size.height))
                } else {
                    var groups: [Bool] = []
                    for op in tile.ops { perform(op, in: ctx, environment: inner, groups: &groups) }
                }
                ctx.restoreGState()
            }
        }
    }

    private func picture(of tile: DisplayList, size: Size2, environment: RenderEnvironment) -> CGImage? {
        let scale = min(environment.scale, 256 / max(size.width, size.height, 1))
        let width = max(1, Int((size.width * scale).rounded(.up)))
        let height = max(1, Int((size.height * scale).rounded(.up)))
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: Self.colorSpace,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.translateBy(x: 0, y: CGFloat(height))
        ctx.scaleBy(x: Double(width) / size.width, y: -Double(height) / size.height)
        var inner = environment
        inner.scale = scale
        var groups: [Bool] = []
        for op in tile.ops { perform(op, in: ctx, environment: inner, groups: &groups) }
        return ctx.makeImage()
    }

    private func fillGradient(_ gradient: InkGradient, path: CGPath, rule: FillRule,
                              transform: FillTransform?, in ctx: CGContext) {
        let colors = gradient.stops.map { $0.color.cgColor } as CFArray
        let locations = gradient.stops.map { CGFloat($0.ratio) }
        guard let cg = CGGradient(colorsSpace: Self.colorSpace, colors: colors, locations: locations) else { return }
        let placement = transform
            ?? FillTransform.default(for: Rect(path.boundingBoxOfPath), centered: gradient.kind == .radial)

        ctx.saveGState()
        ctx.addPath(path)
        ctx.clip(using: rule.cgPathFillRule)
        ctx.concatenate(placement.transform.cgAffineTransform)
        let options: CGGradientDrawingOptions = [.drawsBeforeStartLocation, .drawsAfterEndLocation]
        switch gradient.kind {
        case .linear:
            ctx.drawLinearGradient(cg, start: placement.start.cgPoint, end: placement.end.cgPoint, options: options)
        case .radial:
            ctx.drawRadialGradient(cg, startCenter: placement.start.cgPoint, startRadius: 0,
                                   endCenter: placement.start.cgPoint,
                                   endRadius: placement.start.distance(to: placement.end), options: options)
        }
        ctx.restoreGState()
    }
}
