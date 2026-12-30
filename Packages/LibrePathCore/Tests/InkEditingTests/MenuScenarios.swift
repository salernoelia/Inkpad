import Foundation
@testable import InkEditing
import InkGeometry
import InkModel
import Testing

/// Situations the bars and menus are asked about, and what each should list.
///
/// To cover a new situation, add one `MenuScenario` to `all`; every rule in
/// `MenuTests` then runs against it.
struct MenuScenario: Sendable, CustomTestStringConvertible {
    let testDescription: String
    let bar: ActionMenu?
    /// Everything the bar and its menus should list, and nothing besides.
    let listed: Set<MenuAction>
    let make: @MainActor @Sendable () -> Editor

    init(_ name: String, _ bar: ActionMenu?, _ listed: Set<MenuAction>,
         make: @escaping @MainActor @Sendable () -> Editor) {
        testDescription = name
        self.bar = bar
        self.listed = listed
        self.make = make
    }
}

// MARK: - What gets listed together

extension Set where Element == MenuAction {
    /// What any selected object offers.
    static let anyObject: Self = [
        .copy, .paste, .duplicate, .delete, .cut, .duplicateInPlace, .duplicateTransform,
        .forward, .front, .backward, .back, .flipH, .flipV, .desaturate, .invert, .hueSaturation, .colorBalance,
    ]
    static let onePath: Self = [.simplify, .addAnchors, .reverse, .outlineStroke]
    static let aligning: Self = [.alignLeft, .alignCenter, .alignRight, .alignTop, .alignMiddle, .alignBottom]
    static let distributing: Self = [.distributeH, .distributeV]
    static let booleans: Self = [.unite, .subtract, .intersect, .exclude, .cutShapes]
    static let blending: Self = [.blendStack, .blendH, .blendV]
    /// What any picked point offers.
    static let anyPoint: Self = [.smoothAnchors, .cornerAnchors, .deleteAnchors, .addAnchors, .reverse]
    static let severalPoints: Self = aligning.union([.flipH, .flipV])
}

// MARK: - Drawings to ask about

/// Stands in for the platform's boolean engine, which the core cannot see. It
/// only has to give every operation a result; the platform tests check shapes.
struct StandInBooleans: PathBooleanEngine {
    func combine(_ shapes: [(contours: [PathData], rule: FillRule)], _ operation: BooleanOperation) -> [PathData] {
        let first = shapes.first?.contours ?? []
        return operation == .subtract ? first + first : first
    }

    func pieces(_ contours: [PathData]) -> [[PathData]] { contours.map { [$0] } }

    func outlineStroke(_ paths: [PathData], _ style: LineStyle) -> [PathData] { paths }
}

@MainActor
enum Fixture {
    static let red = InkColor(red: 0.9, green: 0.2, blue: 0.1)
    static let green = InkColor(red: 0.1, green: 0.7, blue: 0.3)
    static let blue = InkColor(red: 0.2, green: 0.3, blue: 0.9)

    static func style(_ fill: InkColor) -> Style {
        Style(fill: .color(fill), stroke: LineStyle(width: 3, color: blue))
    }

    static func path(_ points: [(Double, Double)], closed: Bool = true, fill: InkColor = red) -> Element {
        Element(content: .path(PathData(points: points.map { Vec2($0.0, $0.1) }, closed: closed), style(fill)))
    }

    static func box(_ x: Double, _ y: Double, _ side: Double = 60, fill: InkColor = red) -> Element {
        path([(x, y), (x + side, y), (x + side, y + side), (x, y + side)], fill: fill)
    }

    /// No two of its corners share an x or a y, so that every alignment of them
    /// has something to do.
    static let quad = path([(100, 100), (200, 120), (230, 210), (80, 190)])

    static func text(_ string: String = "Hello") -> Element {
        let box = TextBox(text: string, fontName: "Helvetica", fontSize: 24, width: 100,
                          transform: Transform.rotation(0.3).concatenating(.translation(Vec2(150, 150))))
        return Element(content: .text(box, Style(fill: .color(red))))
    }

    /// The subjects, selected, with an object below and above them so that
    /// restacking has somewhere to go.
    static func selected(_ subjects: [Element], tool: ToolKind = .select) -> Editor {
        var drawing = Drawing(size: Size2(400, 400))
        drawing.append(box(340, 10, 40))
        for element in subjects { drawing.append(element) }
        drawing.append(box(340, 340, 40))
        let editor = Editor(drawing: drawing, booleanEngine: StandInBooleans())
        let ids = editor.elements.map(\.id).dropFirst().dropLast()
        editor.tool = tool
        editor.select(Set(ids))
        return editor
    }

    static func selectedPicture() -> Editor {
        let editor = selected([])
        editor.placeImage(ImageAsset(data: Data([0]), pixelSize: Size2(200, 100), mimeType: "image/png"),
                          at: Vec2(200, 200))
        // Back under the object above, so that it can still be restacked.
        editor.perform(.sendBackward)
        return editor
    }

    /// The subjects under the point pointer, with the anchors at `points` picked.
    static func picked(_ subjects: [Element], _ points: [(Double, Double)]) -> Editor {
        let editor = selected(subjects, tool: .directSelect)
        editor.select([])
        for point in points { editor.tap(Vec2(point.0, point.1)) }
        return editor
    }
}

// MARK: - The situations

extension MenuScenario {
    static let objects: [MenuScenario] = [
        MenuScenario("one shape", .objectBar, .anyObject.union(Set<MenuAction>.onePath)) {
            Fixture.selected([Fixture.box(50, 50)])
        },
        MenuScenario("two shapes", .objectBar,
                     .anyObject.union(Set<MenuAction>.onePath).union(Set<MenuAction>.aligning).union(Set<MenuAction>.booleans).union([.group, .compound, .mask])) {
            Fixture.selected([Fixture.box(50, 50), Fixture.box(80, 90, fill: Fixture.green)])
        },
        MenuScenario("three shapes", .objectBar,
                     .anyObject.union(Set<MenuAction>.onePath).union(Set<MenuAction>.aligning).union(Set<MenuAction>.distributing).union(Set<MenuAction>.booleans)
                         .union(Set<MenuAction>.blending).union([.group, .compound, .mask])) {
            Fixture.selected([Fixture.box(50, 50), Fixture.box(80, 90, fill: Fixture.green),
                              Fixture.box(220, 250, fill: Fixture.blue)])
        },
        MenuScenario("two open lines", .objectBar,
                     .anyObject.union(Set<MenuAction>.onePath).union(Set<MenuAction>.aligning)
                         .union([.group, .compound, .mask, .join, .cutShapes, .unite, .subtract, .intersect, .exclude])) {
            Fixture.selected([Fixture.path([(50, 50), (120, 60), (160, 130)], closed: false),
                              Fixture.path([(60, 200), (140, 180), (170, 260)], closed: false)])
        },
        MenuScenario("a shape with effects", .objectBar,
                     .anyObject.union(Set<MenuAction>.onePath).union([.copyEffects, .pasteEffects, .expandEffects, .clearEffects])) {
            var box = Fixture.box(50, 50)
            box.effects = EffectStack([Effect(.warp(Warp(.flag, bend: 0.5)))])
            let other = Effect(.twirl(angle: 1))
            let editor = Fixture.selected([box])
            let id = editor.selection.elements
            // Pasting should change something.
            editor.perform(.copyEffects)
            editor.edit("Other Effects") { for id in id { editor.drawing.modify(id) { $0.effects?.effects = [other] } } }
            return editor
        },
        MenuScenario("a group", .objectBar, .anyObject.union([.focus, .ungroup, .separate, .simplify])) {
            let editor = Fixture.selected([Fixture.box(50, 50), Fixture.box(150, 150)])
            editor.perform(.group)
            return editor
        },
        MenuScenario("a compound path", .objectBar, .anyObject.union(Set<MenuAction>.onePath).union([.releaseCompound, .separate])) {
            let editor = Fixture.selected([Fixture.box(50, 50), Fixture.box(150, 150)])
            editor.perform(.makeCompoundPath)
            return editor
        },
        MenuScenario("a mask", .objectBar, .anyObject.union(Set<MenuAction>.onePath).union([.releaseMask])) {
            let editor = Fixture.selected([Fixture.box(50, 50), Fixture.box(80, 80, fill: Fixture.green)])
            editor.perform(.makeMask)
            return editor
        },
        MenuScenario("a live mirror", .objectBar, .anyObject.union([.focus, .flatten, .releaseCopies, .expandEffects])) {
            let editor = Fixture.selected([Fixture.box(50, 50)])
            editor.tool = .mirror
            editor.setReplicaLive(true)
            editor.finishReplicaSession(apply: true)
            editor.tool = .select
            return editor
        },
        MenuScenario("a text box", .objectBar, .anyObject.union([.textOnPath, .editText, .outlines, .resetText])) {
            Fixture.selected([Fixture.text()])
        },
        MenuScenario("text and a path", .objectBar,
                     .anyObject.union(Set<MenuAction>.onePath).union(Set<MenuAction>.aligning)
                         .union([.textOnPath, .outlines, .resetText, .group, .mask])) {
            Fixture.selected([Fixture.text(), Fixture.box(50, 220)])
        },
        MenuScenario("a picture", .objectBar,
                     Set<MenuAction>.anyObject.subtracting([.desaturate, .invert, .hueSaturation, .colorBalance])
                         .union([.traceImage])) {
            Fixture.selectedPicture()
        },
    ]

    static let points: [MenuScenario] = [
        MenuScenario("a path under the point pointer", .pathBar,
                     [.selectAllAnchors, .simplify, .addAnchors, .reverse, .outlineStroke, .delete]) {
            Fixture.selected([Fixture.quad], tool: .directSelect)
        },
        MenuScenario("one corner", .pointBar,
                     .anyPoint.union([.splitAtAnchor, .insertAnchor, .selectAllAnchors])) {
            Fixture.picked([Fixture.quad], [(100, 100)])
        },
        MenuScenario("one loose end", .pointBar,
                     .anyPoint.union([.connectAnchors, .insertAnchor, .selectAllAnchors])) {
            Fixture.picked([Fixture.path([(50, 50), (120, 60), (160, 130)], closed: false)], [(50, 50)])
        },
        MenuScenario("two neighbouring corners", .pointBar,
                     .anyPoint.union(Set<MenuAction>.severalPoints)
                         .union([.mergeAnchors, .splitAtAnchor, .insertAnchor, .selectAllAnchors])) {
            Fixture.picked([Fixture.quad], [(100, 100), (200, 120)])
        },
        MenuScenario("two opposite corners", .pointBar,
                     .anyPoint.union(Set<MenuAction>.severalPoints).union([.connectAnchors, .splitAtAnchor, .selectAllAnchors, .simplify])) {
            Fixture.picked([Fixture.quad], [(100, 100), (230, 210)])
        },
        MenuScenario("three corners", .pointBar,
                     .anyPoint.union(Set<MenuAction>.severalPoints).union(Set<MenuAction>.distributing)
                         .union([.splitAtAnchor, .insertAnchor, .selectAllAnchors, .simplify])) {
            Fixture.picked([Fixture.quad], [(100, 100), (200, 120), (230, 210)])
        },
        MenuScenario("every corner", .pointBar,
                     .anyPoint.union(Set<MenuAction>.severalPoints).union(Set<MenuAction>.distributing).union([.splitAtAnchor, .insertAnchor, .simplify])) {
            Fixture.picked([Fixture.quad], [(100, 100), (200, 120), (230, 210), (80, 190)])
        },
        MenuScenario("an end of each of two lines", .pointBar,
                     .anyPoint.union(Set<MenuAction>.severalPoints).union([.connectAnchors, .mergeAnchors, .selectAllAnchors])) {
            Fixture.picked([Fixture.path([(50, 50), (120, 60), (160, 130)], closed: false),
                            Fixture.path([(60, 200), (140, 180), (170, 260)], closed: false)],
                           [(160, 130), (170, 260)])
        },
    ]

    static let all: [MenuScenario] = [
        MenuScenario("nothing selected", nil, []) { makeEditor() },
    ] + objects + points
}
