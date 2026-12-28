import CoreGraphics
import Foundation
import InkCoreGraphics
import InkGeometry
import InkModel
import Testing

/// Area by sampling cell centres, independent of contour orientation.
private func area(_ paths: [PathData], step: Double = 0.25) -> Double {
    guard let bounds = Rect.union(paths.map(\.bounds)) else { return 0 }
    var count = 0
    var y = bounds.minY + step / 2
    while y < bounds.maxY {
        var x = bounds.minX + step / 2
        while x < bounds.maxX {
            if PathData.contains(Vec2(x, y), paths: paths, fillRule: .evenOdd) { count += 1 }
            x += step
        }
        y += step
    }
    return Double(count) * step * step
}

private func square(_ x: Double, _ y: Double, _ side: Double) -> (contours: [PathData], rule: FillRule) {
    ([.rectangle(Rect(x: x, y: y, width: side, height: side))], .nonZero)
}

@Suite struct BooleanEngineTests {
    let engine = CGPathBooleanEngine()

    @Test(arguments: [(BooleanOperation.union, 175.0), (.intersection, 25), (.subtract, 75), (.exclude, 150)])
    func overlappingSquares(operation: BooleanOperation, expected: Double) {
        let result = engine.combine([square(0, 0, 10), square(5, 5, 10)], operation)
        #expect(abs(area(result) - expected) < 1.5)
        #expect(result.allSatisfy { $0.closed })
    }

    @Test func subtractingAnInnerShapeLeavesAHole() {
        let result = engine.combine([square(0, 0, 20), square(5, 5, 10)], .subtract)
        #expect(result.count == 2)
        #expect(abs(area(result) - 300) < 2)
    }

    @Test func subtractingEverythingLeavesNothing() {
        #expect(engine.combine([square(2, 2, 4), square(0, 0, 10)], .subtract).isEmpty)
    }

    @Test func curvedShapesKeepCurves() {
        let circle = { (x: Double) -> (contours: [PathData], rule: FillRule) in
            ([.oval(in: Rect(x: x, y: 0, width: 20, height: 20))], .nonZero)
        }
        let result = engine.combine([circle(0), circle(10)], .union)
        #expect(result.count == 1)
        #expect(result[0].segments.contains { !$0.isLine })
        // Two discs of radius 10 with centres 10 apart.
        let lens = 2 * 100 * acos(0.5) - 5 * (400.0 - 100).squareRoot()
        #expect(abs(area(result) - (200 * .pi - lens)) < 4)
    }

    @Test func strokeOutline() {
        let line = PathData.line(from: Vec2(0, 0), to: Vec2(100, 0))
        let butt = engine.outlineStroke([line], LineStyle(width: 10, cap: .butt))
        #expect(abs(area(butt) - 1000) < 10)
        let dashed = engine.outlineStroke([line], LineStyle(width: 10, cap: .butt, dash: [10, 10]))
        #expect(dashed.count == 5)
        let arrowed = engine.outlineStroke([line], LineStyle(width: 4, cap: .butt, endArrow: .arrow1))
        let bounds = Rect.union(arrowed.map(\.bounds))!
        #expect(bounds.height > 10 && abs(bounds.maxX - 100) < 0.1)
    }

    @Test func pathConversionRoundTrips() {
        let original = PathData.roundedRectangle(Rect(x: 1, y: 2, width: 30, height: 20), cornerRadius: 5)
        let converted = CGPath.make([original]).pathData
        #expect(converted.count == 1)
        #expect(converted[0].closed)
        #expect(converted[0].bounds == original.bounds)
        #expect(abs(converted[0].length - original.length) < 0.01)
    }
}

@Suite struct ZipTests {
    let entries = [
        "manifest.json": Data(#"{"version":2}"#.utf8),
        "drawing.json": Data(repeating: 65, count: 100_000),
        "images/abc": Data((0..<256).map { UInt8($0) }),
        "empty": Data(),
    ]

    @Test func roundTrip() throws {
        let packed = try Zip.pack(entries)
        #expect(Zip.isZip(packed))
        #expect(packed.count < 5000, "repetitive data is compressed")
        let unpacked = try Zip.unpack(packed)
        #expect(unpacked == entries)
        let again = try Zip.pack(entries)
        #expect(again == packed, "output is reproducible")
    }

    @Test func systemToolsCanReadTheArchive() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appending(path: "a.zip")
        try Zip.pack(entries).write(to: file)

        #if os(macOS)
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/unzip")
        process.arguments = ["-tq", file.path()]
        process.standardOutput = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        #expect(process.terminationStatus == 0)
        #endif
    }

    @Test func damageIsDetected() throws {
        var packed = try Zip.pack(entries)
        #expect(throws: ZipError.self) { try Zip.unpack(packed.prefix(packed.count / 2)) }
        #expect(throws: ZipError.self) { try Zip.unpack(Data("not a zip file at all, sorry".utf8)) }
        let at = packed.firstRange(of: Data("version".utf8)).map(\.lowerBound) ?? 60
        packed[at] ^= 0xff
        #expect(throws: ZipError.self) { try Zip.unpack(packed) }
    }

    @Test func gzipRoundTrip() throws {
        for data in [Data(), Data("<svg/>".utf8), Data(repeating: 7, count: 70_000)] {
            let zipped = try Zip.gzip(data)
            #expect(Zip.isGzip(zipped))
            let unzipped = try Zip.gunzip(zipped)
            #expect(unzipped == data)
        }
        #expect(throws: ZipError.self) { try Zip.gunzip(Data([0x1f, 0x8b, 8])) }
    }
}

@Suite struct TextLayoutTests {
    let engine = CoreTextLayoutEngine()

    @Test func narrowerBoxesWrapToMoreLines() {
        let wide = engine.layout(TextBox(text: "one two three four", fontName: "Helvetica", fontSize: 20, width: 500))
        let narrow = engine.layout(TextBox(text: "one two three four", fontName: "Helvetica", fontSize: 20, width: 60))
        #expect(narrow.naturalSize.height > wide.naturalSize.height * 2)
        #expect(wide.glyphs.count == narrow.glyphs.count)
    }

    @Test func alignmentShiftsGlyphs() {
        func minX(_ alignment: TextAlign) -> Double {
            engine.layout(TextBox(text: "Hi", fontName: "Helvetica", fontSize: 20, alignment: alignment, width: 200)).glyphBounds!.minX
        }
        #expect(minX(.left) < 5)
        #expect(minX(.center) > 80 && minX(.center) < 100)
        #expect(minX(.right) > 170)
    }

    @Test func unknownFontFallsBack() {
        let box = TextBox(text: "A", fontName: "NoSuchFont-Regular", fontSize: 20, width: 100)
        var helvetica = box
        helvetica.fontName = "Helvetica"
        #expect(engine.layout(box).glyphs == engine.layout(helvetica).glyphs)
    }

    @Test func textOnPathReportsOverflow() {
        let short = PathData.line(from: .zero, to: Vec2(40, 0))
        let layout = engine.layout(TextRun(text: "far too long for this", fontName: "Helvetica", fontSize: 20), along: short)
        #expect(layout.overflow)
        #expect(!layout.glyphs.isEmpty)
        #expect(layout.glyphBounds!.maxX <= 42)
        #expect(engine.layout(TextRun(text: "", fontName: "Helvetica", fontSize: 20), along: short).glyphs.isEmpty)
    }
}
