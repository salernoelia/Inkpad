# Inkpad rewrite plan

The rewritten app has since been renamed LibrePath; paths and names below are the original ones.

Status: proposal, nothing implemented. Written 2026-12-28 against commit `4b649e2`, Xcode 27.3, Swift 6.4.

Goal: rewrite Inkpad in Swift + SwiftUI as an iPad and macOS app. iPad layout first, separate desktop layout second. Canvas must stay at display refresh rate on large drawings. Core stays platform-neutral so it can be ported later.

---

## 1. Starting point (measured)

| Area | Legacy location | LOC | Fate |
|---|---|---|---|
| UI (controllers, custom controls) | `Classes/` | 15.1k | Rewritten in SwiftUI |
| Model | `Inkpad-Core/Model/` | 13.9k | Ported to Swift value types |
| Boolean ops (livarot, C++) | `Inkpad-Core/livarot/` | 11.2k | Replaced by `CGPath` ops behind a protocol |
| SVG import | `Inkpad-Core/SVG/` | 3.3k | Ported |
| Controllers (selection, commands, properties, guides) | `Inkpad-Core/Controllers/` | 3.3k | Ported into `InkEditing` |
| Tools | `Inkpad-Core/Tools/` | 2.4k | Ported as state machines |
| Utilities, additions, curve fit | `Inkpad-Core/{Utilities,Additions,CurveFit}/` | 2.4k | Ported or dropped |

Facts that shape the plan:

- No tests exist.
- Canvas renders on the main thread in `drawRect` with Core Graphics (`Classes/WDCanvas.m:471`). During pinch it skips rendering and shows outlines.
- Selection overlay is OpenGL ES 1, with GL calls inside model classes (`WDElement`, `WDPath`, `WDText`, `WDTextPath`, `WDBezierNode`).
- Model is a mutable object graph tied to `NSUndoManager` invocations (92 call sites) and 22 notification names.
- Native file format is an `NSKeyedArchiver` graph of 19 `WD*` classes.
- Legacy build fails on Xcode 27.3: deployment targets 11.0 / 13.5 are below the minimum of 15.0, then `Inkpad-Core/Model/WDLayer.m:160` fails with an ambiguous `setOpacity:` selector. No other errors surfaced, but the build stopped at that file.
- The legacy build runs `genstrings` and rewrites `en.lproj/Localizable.strings` on every build.
- `WDTool` already separates platform input (`touchesBegan…`, `mouseDown…`) from abstract events (`beginWithEvent:` / `moveWithEvent:` / `endWithEvent:` with document-space points). The port keeps that split.

---

## 2. Decisions

Defaults chosen so work can start. Each can be flipped before the phase noted.

| # | Decision | Default | Flip before |
|---|---|---|---|
| D1 | Minimum OS | iPadOS 26, macOS 26 | Phase 0 |
| D2 | Mac technology | Native SwiftUI + AppKit canvas host, not Catalyst | Phase 2 |
| D3 | Bundle ID and app name | New ID under your own team; legacy uses `org.benburton.inkpad`, which belongs to upstream | Phase 0 |
| D4 | Native file format | New v2 container, new extension (working name `.inkpad2`); legacy `.inkpad` opens import-only | Phase 1 |
| D5 | Container packaging | ZIP via ZIPFoundation (MIT). Only third-party dependency | Phase 1 |
| D6 | Boolean ops backend | `CGPath` boolean API. livarot kept in `Legacy/` as test oracle | Phase 3 |
| D7 | Dropped features | Openclipart browser, in-app email, Twitter/Social, custom gallery, HTML help | Phase 4 |
| D8 | License | MPL 2.0 stays. Ported files are derived work; source stays public | n/a |

---

## 3. Repository layout

```
Inkpad/
├── Legacy/                         everything at repo root today, moved as-is
├── Packages/
│   ├── InkpadCore/                 pure Swift: stdlib + Foundation only
│   │   └── Sources/
│   │       ├── InkGeometry/
│   │       ├── InkModel/
│   │       ├── InkEditing/
│   │       └── InkFormats/
│   └── InkpadPlatform/             Apple frameworks allowed
│       └── Sources/
│           ├── InkCoreGraphics/
│           ├── InkLegacyImport/
│           └── InkCanvas/
├── App/                            SwiftUI multiplatform target (iPadOS, macOS)
├── Extensions/
│   ├── Thumbnails/
│   └── QuickLook/
├── Fixtures/                       goldens and test documents
├── Inkpad.xcodeproj                new project
└── docs/REWRITE_PLAN.md
```

Dependency rule, enforced by the build: `InkpadCore` imports nothing from Apple except Foundation. `InkpadPlatform` depends on `InkpadCore`. `App` depends on both. Nothing depends on `Legacy/`.

---

## 4. InkpadCore (portable)

### 4.1 InkGeometry

Replaces `WDBezierSegment`, `WDUtilities`, `FitCurves.m`, and parts of `WDPath`.

```swift
public struct Vec2: Hashable, Sendable, Codable { public var x, y: Double }
public struct Size2: Hashable, Sendable, Codable { public var width, height: Double }
public struct Rect: Hashable, Sendable, Codable { public var origin: Vec2; public var size: Size2 }
public struct Transform: Hashable, Sendable, Codable { public var a, b, c, d, tx, ty: Double }

public struct BezierNode: Hashable, Sendable, Codable {
    public var inPoint, anchor, outPoint: Vec2
}
public struct PathData: Hashable, Sendable, Codable {
    public var nodes: [BezierNode]
    public var closed: Bool
}
public struct BezierSegment: Sendable { public var p0, c1, c2, p1: Vec2 }
```

Functions to port, each with unit tests:

- Segment: split at t, bounds, length, flatten to tolerance, nearest point, point and tangent at t, intersection with rect and with another segment.
- Path: bounds, contains point for both fill rules, reverse, add anchors at midpoints, split at node, split at t, join two open paths.
- Curve fit: Schneider algorithm from `FitCurves.m`, used by freehand and eraser.
- Shape generators: rectangle with corner radius, oval, star, polygon, line, spiral.
- Transform: concat, invert, apply to point, rect and path.

### 4.2 InkModel

Replaces the 19 `NSCoding` classes with value types. All `Sendable`, `Codable`, `Hashable`.

```swift
public struct ElementID: Hashable, Sendable, Codable { public var raw: UInt64 }
public struct LayerID: Hashable, Sendable, Codable { public var raw: UInt64 }
public struct ImageID: Hashable, Sendable, Codable { public var sha256: String }

public struct Drawing {
    public var size: Size2
    public var units: Unit                       // in, mm, cm, pt, px
    public var layers: [Layer]
    public var activeLayer: LayerID
    public var settings: DrawingSettings         // snap points/edges/grid, dynamic guides,
                                                 // show grid, grid spacing, isolate active layer,
                                                 // outline mode, rulers visible
    public var images: [ImageID: ImageAsset]     // bytes shared by reference
}

public struct Layer {
    public var id: LayerID
    public var name: String
    public var visible, locked: Bool
    public var opacity: Double
    public var highlightColor: Color
    public var elements: [Element]
}

public struct Element: Identifiable {
    public var id: ElementID
    public var opacity: Double
    public var blendMode: BlendMode
    public var shadow: Shadow?
    public var content: Content
}

public indirect enum Content {
    case path(PathData, Style)
    case compoundPath([PathData], FillRule, Style)
    case text(TextBox, Style)                    // WDText: string, font, size, alignment, width, transform
    case textOnPath(PathData, TextRun, Style)    // WDTextPath: adds start offset and alignment
    case image(ImageID, Transform)
    case group([Element])
}

public struct Style {
    public var fill: Fill?                       // .color(Color) | .gradient(Gradient)
    public var fillTransform: FillTransform?     // start, end, transform
    public var stroke: StrokeStyle?              // width, cap, join, color, dash, start/end arrowhead
    public var masked: [Element]?                // non-nil means this shape is a mask
}
```

Supporting types: `Color` (HSBA, same as legacy), `Gradient` (linear or radial, stops with color and ratio), `Shadow` (color, radius, offset, angle), `Arrowhead` (legacy named set), `BlendMode`, `FillRule`.

Derived data is never stored in the model. A side cache keyed by `ElementID` holds bounds, style bounds and flattened outlines, and is invalidated by change sets.

### 4.3 Three seams for anything platform-specific

```swift
public protocol PathBooleanEngine: Sendable {
    func combine(_ paths: [[PathData]], _ op: BooleanOp, fillRule: FillRule) -> [PathData]
    func outlineStroke(_ path: [PathData], _ stroke: StrokeStyle) -> [PathData]
}

public protocol TextLayoutEngine: Sendable {
    func layout(_ box: TextBox) -> TextLayout              // glyph outlines, positions, bounds
    func layout(_ run: TextRun, along path: PathData) -> TextLayout
    func fontFamilies() -> [FontFamily]
}

public struct DisplayList: Sendable { public var ops: [DrawOp] }
public enum DrawOp: Sendable {
    case fill(PathRef, Fill, FillTransform?, FillRule)
    case stroke(PathRef, StrokeStyle)
    case glyphs(TextLayout, Style)
    case image(ImageID, Transform)
    case pushClip(PathRef, FillRule), popClip
    case pushGroup(opacity: Double, blend: BlendMode, shadow: Shadow?), popGroup
}
```

Core produces a `DisplayList` and consumes the two engines. It never draws. A port to another platform implements these three and nothing else.

Cost of this separation over a Core Graphics–typed core: own geometry types (about 500 lines, mostly needed anyway) and conversion at the boundary. Not included: any non-Apple implementation.

### 4.4 InkEditing

Replaces `WDDrawingController`, `WDPropertyManager`, `WDDynamicGuideController`, `WDToolManager`, `WDPickResult`, and all 13 tool classes.

```swift
public struct EditorState: Sendable {
    public var drawing: Drawing
    public var selection: Selection          // element IDs plus selected node indices per path
    public var activeTool: ToolKind
    public var defaults: StyleDefaults       // fill, stroke, shadow, font applied to new objects
}

public final class Editor {
    public private(set) var state: EditorState
    public func canPerform(_ command: Command) -> Bool
    public func perform(_ command: Command) -> ChangeSet
    public func pointer(_ phase: PointerPhase, _ event: PointerEvent) -> ChangeSet
    public func undo() -> ChangeSet
    public func redo() -> ChangeSet
    public var overlay: [OverlayPrimitive] { get }
}

public struct ChangeSet: Sendable {
    public var dirty: Rect?                  // document space, for tile invalidation
    public var changedElements: Set<ElementID>
    public var selectionChanged, layersChanged, settingsChanged: Bool
}

public struct PointerEvent: Sendable {
    public var location, snapped: Vec2       // document space
    public var tapCount: Int
    public var modifiers: Modifiers          // shift, option, control, secondaryTouch
    public var pressure: Double
    public var device: PointerDevice         // touch, pencil, mouse
    public var viewScale: Double
}
```

**Undo.** A stack of `(before, after, selection, name)` drawing snapshots. Copy-on-write means unchanged layers share storage, so a snapshot costs roughly one changed layer array. Gestures open a transaction on begin and commit one entry on end.

**Gesture previews.** While dragging, scaling or rotating, the model does not change. The tool holds a preview transform and emits overlay primitives. The model changes once on commit. Legacy works the same way (`WDCanvas.transforming`, `selectionTransform`).

**Spatial index.** Per-layer R-tree over style bounds, used by hit testing, marquee selection, snapping candidates and display-list culling.

**Commands.** One enum, taken from the legacy `WDDrawingController` and `WDCanvasController` API. Each case has a `canPerform` rule.

| Group | Commands |
|---|---|
| Edit | undo, redo, cut, copy, paste, delete, duplicate, duplicateInPlace, duplicateAndTransformAgain, transformAgain, selectAll, selectAllOnActiveLayer, selectNone |
| Object | group, ungroup, makeCompoundPath, releaseCompoundPath, makeMask, releaseMask, placeImage |
| Arrange | bringForward, bringToFront, sendBackward, sendToBack, align (left, center, right, top, middle, bottom), distributeHorizontally, distributeVertically, flipHorizontally, flipVertically, nudge (4 directions) |
| Path | addAnchors, deleteAnchors, joinPaths, reversePathDirection, outlineStroke, unite, intersect, subtractFront, exclude |
| Text | placeTextOnPath, createTextOutlines, resetTextTransform, editText |
| Color | blendBackToFront, blendHorizontally, blendVertically, desaturate, invertColors, adjustHueSaturation, adjustColorBalance |
| Style | setProperty for 21 properties: fill, fill color, fill gradient, stroke visible, stroke color, width, cap, join, dash pattern, start arrow, end arrow, opacity, blend mode, shadow visible, shadow color, shadow angle, shadow offset, shadow radius, font name, font size, text alignment |
| Layers | add, delete, duplicate, move, rename, setVisible, setLocked, setOpacity, activate |
| Document | setSize, setUnits, setGridSpacing, toggles for grid, snap to grid/points/edges, dynamic guides, isolate layer, outline mode, rulers |

**Tools.** 18 palette entries from 13 legacy classes.

| Tool | Legacy class | Notes |
|---|---|---|
| Select, Group Select | `WDSelectionTool` | marquee, move, node edit, handle drag, gradient handles, text box handles |
| Pen | `WDPenTool` | |
| Add Anchor | `WDAddAnchorTool` | |
| Scissors | `WDScissorTool` | |
| Freehand, Closed Freehand | `WDFreehandTool` | uses curve fit |
| Eraser | `WDEraserTool` | uses boolean engine |
| Rectangle, Oval, Star, Polygon, Line, Spiral | `WDShapeTool` | tool options: corner radius, sides, points, decay |
| Text | `WDTextTool` | |
| Eyedropper | `WDEyedropperTool` | |
| Scale, Rotate | `WDScaleTool`, `WDRotateTool` | pivot point |

Snapping flags carried over from `WDPickResult.h`: nodes, edges, grid, fills, locked, selected only, subelement, dynamic guides.

### 4.5 InkFormats

- **v2 codec.** `DrawingArchive` = `manifest.json` (format version, app version), `drawing.json` (`Codable` model), `images/<sha256>`, `thumbnail.png`. Core reads and writes an in-memory entry map (`[String: Data]`). ZIP packaging happens in `InkpadPlatform`.
- **SVG import.** Port of `WDSVGParser` and its style, path and transform parsers. Elements covered today: `svg`, `g`, `defs`, `symbol`, `use`, `path`, `rect`, `circle`, `ellipse`, `line`, `polyline`, `polygon`, `image`, `text`, `tspan`, `tref`, `textPath`, `linearGradient`, `radialGradient`, `stop`, `clipPath`, `inkpad:setting`. Named colors from `SVGColors.plist`.
- **SVG export.** Port of the per-element `SVGElement` methods and `WDXMLElement`, including the `inkpad:thumbnail` and `inkpad:setting` metadata. SVGZ is gzip of the same output.

---

## 5. InkpadPlatform (Apple)

### 5.1 InkCoreGraphics

- `Vec2`/`Rect`/`Transform`/`PathData` ↔ `CGPoint`/`CGRect`/`CGAffineTransform`/`CGPath`.
- `CGPathBooleanEngine`: `union`, `intersection`, `subtracting`, `symmetricDifference`, and `copy(strokingWithWidth:…)` for outline stroke.
- `CoreTextLayoutEngine`: box layout via `CTFramesetter`, on-path layout via glyph advances, glyph outlines via `CTFontCreatePathForGlyph`. User fonts registered with `CTFontManagerRegisterFontsForURL`.
- `CGDisplayListRenderer`: draws a `DisplayList` into any `CGContext`. Used for tiles, thumbnails, PNG, JPEG, PDF and printing, so screen and export always match.
- Exporters: PNG, JPEG, PDF.
- ZIP packaging of `DrawingArchive`.

### 5.2 InkLegacyImport

Reads legacy `.inkpad` files. `NSKeyedUnarchiver.setClass(_:forClassName:)` maps the 19 archived class names to private Swift shim classes that implement only `init(coder:)`, then converts to `Drawing`.

Classes: `WDDrawing`, `WDLayer`, `WDElement`, `WDStylable`, `WDAbstractPath`, `WDPath`, `WDCompoundPath`, `WDTextPath`, `WDText`, `WDImage`, `WDImageData`, `WDGroup`, `WDBezierNode`, `WDColor`, `WDGradient`, `WDGradientStop`, `WDFillTransform`, `WDShadow`, `WDStrokeStyle`.

Keys per class are listed in Appendix A. Known traps to verify in Phase 1:

- Layer highlight colors are archived `UIColor` objects. macOS has no `UIColor`, so it needs a shim class too.
- Points and transforms were written with UIKit's `NSCoder` additions. macOS decodes them differently, so parse the stored values directly.
- `WDBezierNode` stores its three points as one blob under `WDPointArrayKey`. Check float width and byte order.
- Elements hold back-references to layer and group (`WDLayerKey`, `WDGroupKey`). Ignore them; the tree position is authoritative.

### 5.3 InkCanvas

View structure, identical on both platforms:

```
CanvasHostView (UIView | NSView)
├── tileLayer        CALayer grid, contents = background-rasterized bitmaps
├── liftLayer        selected elements during a drag, rasterized once, moved by transform
├── gridLayer        grid lines, page border, isolation dim
└── overlayLayer     CAMetalLayer: outlines, anchors, handles, marquee, guides, pivot
```

**Tile renderer**

- Tiles are 512 × 512 device pixels, keyed by (column, row, scale bucket, content version).
- Rasterized on a concurrent queue from an immutable `Drawing` snapshot using `CGDisplayListRenderer`. Value types make this safe without locks.
- `ChangeSet.dirty` invalidates intersecting tiles only.
- Pan: existing tiles move on the GPU; newly exposed tiles fill in.
- Zoom: existing tiles scale on the GPU during the gesture, then re-rasterize at the exact scale when the gesture settles or drifts past 1.5× from the tile scale.
- Tile cache is LRU with a byte budget.
- Outline mode is a display-list flag, so it uses the same path.

**Lifted selection.** On drag start, selected elements are rasterized once into `liftLayer` and removed from the tiles beneath. The drag then only changes a layer transform. If the selection or anything overlapping it uses a non-normal blend mode or a mask, compositing order matters, so that case falls back to throttled re-rasterization of affected tiles.

**Overlay.** Core emits `[OverlayPrimitive]` (line, polyline, anchor, handle, rect, guide). One instanced Metal pipeline draws them. This is a direct port of the OpenGL ES code in `WDSelectionView` and `WDGLUtilities`.

**Input adapters**

| | iPad (`CanvasUIView`) | Mac (`CanvasNSView`) |
|---|---|---|
| Primary pointer | `touchesBegan/Moved/Ended` with coalesced and predicted touches | `mouseDown/Dragged/Up` |
| Pan, zoom | two-finger pan and pinch recognizers | scroll wheel, magnify, space-drag |
| Hover | `UIHoverGestureRecognizer` (Pencil and pointer) | tracking area |
| Modifiers | hardware keyboard flags; second finger acts as modifier, as in legacy | `flagsChanged` |
| Pencil | `UIPencilInteraction`: double-tap switches to previous tool, squeeze opens tool palette | n/a |

---

## 6. App

### 6.1 Structure

```
App/
├── InkpadApp.swift               DocumentGroup + .commands
├── Document/InkpadDocument.swift ReferenceFileDocument; snapshot is a Drawing value
├── Editor/EditorModel.swift      @Observable @MainActor wrapper around InkEditing.Editor
├── Editor/CommandRegistry.swift  one entry per command
├── Canvas/                       representables for CanvasUIView / CanvasNSView
├── Inspectors/                   shared sections
├── Components/                   shared custom controls
├── Layout/iPad/
└── Layout/Mac/
```

`InkpadDocument` reads v2, legacy `.inkpad`, SVG and SVGZ. It writes v2 only. Core undo entries are mirrored into the scene's `UndoManager` so system undo gestures, the Edit menu and autosave dirty tracking all work.

`CommandRegistry` holds one record per command: id, localized title, SF Symbol, default shortcut, enabled rule, action. Mac menus, iPad keyboard shortcuts, toolbars and context menus are all generated from it.

### 6.2 Shared inspector sections

| Section | Replaces | Contents |
|---|---|---|
| Fill | `WDFillController`, `WDColorController`, `WDGradientController`, `WDGradientEditor` | none / color / gradient, HSB sliders, gradient stops, linear or radial |
| Stroke | `WDStrokeController`, `WDLineAttributePicker`, `WDArrowController` | width, cap, join, dash pattern, arrowheads, color |
| Shadow | `WDShadowController` | on/off, color, radius, offset, angle dial |
| Text | `WDFontController`, `WDFontLibraryController`, `WDTextController` | system font picker, size, alignment, import font file |
| Appearance | `WDBlendModeController` | opacity, blend mode |
| Arrange | `WDMenu` arrange items | align, distribute, order, flip |
| Layers | `WDLayerController`, `WDLayerCell` | reorder, rename, hide, lock, opacity, thumbnail, isolate |
| Swatches | `WDSwatchController` | grid of saved colors and gradients |
| Color adjust | `WDHueSaturationController`, `WDColorBalanceController` | live preview, commit or cancel |
| Document | `WDSettingsController`, `WDPageSizeController`, `WDUnitsController` | page size presets, units, grid, snapping, rulers, outline mode |

Shared custom controls to build: color well, HSB slider, gradient stop editor, angle dial, dash editor, arrowhead picker, scrub-to-adjust number field, eyedropper loupe, rulers.

### 6.3 iPad layout (first)

- Canvas fills the screen under everything.
- Tool rail: floating vertical strip on the leading edge, draggable to the trailing edge. Shape and freehand variants in a long-press flyout.
- Tool options bar: bottom center, shown only for tools with options.
- Top bar: document title menu, undo, redo, menus for Object / Arrange / Path / Color, style chips for fill, stroke, shadow and text that open popovers, layers button, share.
- Layers: popover in compact widths, trailing sidebar when width allows.
- Hardware keyboard: all shortcuts from the registry.

### 6.4 Mac layout (second)

- Window toolbar: tools, zoom, share.
- Leading sidebar: layers.
- Trailing inspector: Fill, Stroke, Shadow, Text, Appearance, Arrange stacked and always visible.
- Menu bar: File, Edit, Object, Arrange, Path, Color, View, Window.
- Right-click context menu on canvas.

### 6.5 Default shortcuts (proposed)

| Tools | | Commands | |
|---|---|---|---|
| Select | V | Group / Ungroup | ⌘G / ⇧⌘G |
| Group Select | A | Compound path make / release | ⌘8 / ⌥⌘8 |
| Pen | P | Mask make / release | ⌘7 / ⌥⌘7 |
| Add Anchor | + | Bring forward / to front | ⌘] / ⇧⌘] |
| Scissors | C | Send backward / to back | ⌘[ / ⇧⌘[ |
| Freehand | N | Join paths | ⌘J |
| Eraser | E | Transform again | ⌘D |
| Rectangle | M | Duplicate | ⇧⌘D |
| Oval | L | Select all / none | ⌘A / ⇧⌘A |
| Text | T | Outline mode | ⌘Y |
| Eyedropper | I | Grid / Rulers | ⌘' / ⌘R |
| Scale | S | Zoom to fit / in / out | ⌘0 / ⌘+ / ⌘− |
| Rotate | R | Nudge, big nudge | arrows, ⇧ arrows |

### 6.6 Apple-native replacements

| Legacy | New |
|---|---|
| 79 PNG icons in `Images/` | SF Symbols; custom symbols only where none fits (pen tool, anchors) |
| 14 XIBs, 1 storyboard | SwiftUI |
| `WDBrowserController`, `WDSamplesController` | `DocumentGroup` browser; samples offered from a menu |
| `WDPalette` floating windows | popovers, sidebar, inspector |
| `WDFontManager` UI | system font picker; file importer for user fonts |
| `UIImagePickerController` | `PhotosPicker`, drag and drop, file importer |
| `UIDocumentInteractionController`, MessageUI | `ShareLink` |
| `.strings` in 12 languages | one String Catalog; existing keys kept so translations carry over |
| Light mode only | light and dark |

---

## 7. Testing

| Layer | Method |
|---|---|
| Geometry | unit tests per function; property tests for split/join/flatten round trips |
| Renderer | golden images: new renderer vs PNGs dumped from legacy; pass when mean absolute pixel difference is under 1% and no 64 px block exceeds 5% |
| Legacy import | every fixture decodes; element counts and bounds match values dumped from legacy |
| SVG | import fixtures → compare render to golden; export → re-import → model equal |
| Tools and commands | scripted `PointerEvent` sequences and commands against `Editor`, assert resulting model; runs headless |
| Boolean ops | `CGPath` result vs livarot result on fixture pairs, compared by area and bounds |
| Performance | signposts and XCTest metrics in an app test target; targets in section 8 |
| Portability | CI job runs `swift test` for `InkpadCore` on Linux |

CI on GitHub Actions replaces `.travis.yml`: core tests on macOS and Linux, platform tests on macOS, app build for iPad simulator and macOS.

---

## 8. Performance targets

Proposed, not yet measured. Phase 0 records legacy numbers on the same documents for comparison.

| Scenario | Target |
|---|---|
| Pan and zoom, largest sample | no dropped frames at display refresh rate |
| Visible tiles sharp after zoom settles | under 150 ms |
| Drag 500 selected objects | overlay at display refresh rate |
| Hit test, 10,000 elements | under 1 ms |
| Open 10,000-path document to first full frame | under 1 s |
| Tile cache memory | under 400 MB |
| Undo or redo | under 16 ms excluding tile refresh |

---

## 9. Phases

Each phase ends with something runnable and a gate. Sizes are relative.

### Phase 0: Baseline and scaffold (S)

1. Create branch `swift-rewrite`. Move current root into `Legacy/`.
2. Fix legacy build: raise both deployment targets to 15.0, disambiguate the `setOpacity:` call at `WDLayer.m:160`, remove the `genstrings` build phase, fix anything that surfaces next.
3. Add a debug hook to the legacy app: when launched with `INKPAD_DUMP_GOLDENS=<dir>`, write for each fixture a PNG at 2×, SVG, PDF, and a JSON summary (element count, bounds per layer).
4. Fixtures: the 6 files in `Samples/`, plus about 15 single-feature documents built in code by the hook: dashes, each arrowhead, linear and radial gradients, masks, compound paths under both fill rules, text box, text on path, image, each blend mode, shadows, layer opacity, nested groups.
5. Record legacy frame times for pan, zoom and drag on the largest sample.
6. Create `Packages/InkpadCore`, `Packages/InkpadPlatform`, new `Inkpad.xcodeproj` with empty multiplatform app target, CI workflow.

Gate: goldens committed under `Fixtures/`; empty app launches on iPad simulator and Mac; CI green.

### Phase 1: Model, import, render, headless (L)

1. `InkGeometry` with tests.
2. `InkModel` types.
3. `InkLegacyImport` for all 19 classes.
4. Display-list builder in core; `CGDisplayListRenderer`; `CoreTextLayoutEngine`.
5. v2 codec and ZIP packaging.
6. Command-line tool `inkpad-render <file> <out.png>`.

Gate: every fixture imports and renders within golden tolerance in `swift test`. v2 round trip is lossless. Core tests pass on Linux.

### Phase 2: Canvas and document shell (M)

1. `CanvasHostView` for UIKit and AppKit, tile renderer, pan and zoom.
2. `InkpadDocument` with `DocumentGroup`; open legacy, v2; save v2.
3. Grid, page border, rulers, zoom to fit.
4. Thumbnail extension on the shared renderer.

Gate: viewer-grade app on iPad and Mac. Pan and zoom targets met on largest sample.

### Phase 3: Editing engine (XL)

Order chosen so each step is usable alone.

1. `Editor`, selection, spatial index, hit testing, undo stack.
2. Metal overlay; Select tool: marquee, move, scale handles.
3. Commands: Edit group, Arrange group, Object group.
4. Shape tools and tool options.
5. Node editing, Pen, Add Anchor, Scissors.
6. Snapping and dynamic guides.
7. Scale and Rotate tools with pivot, transform again.
8. `CGPathBooleanEngine`; Path commands; Eraser; Freehand with curve fit.
9. Text tool, text on path, create outlines.
10. Eyedropper; Color commands.
11. Lifted-selection drag path and its blend-mode fallback.

Gate: every command in 4.4 and every tool has a scripted test. Drag target met. Boolean results match livarot on fixtures within tolerance.

### Phase 4: iPad interface (L)

1. `CommandRegistry`, top bar menus, tool rail, tool options bar.
2. Shared components (6.2), then inspector sections in this order: Fill, Stroke, Layers, Appearance, Shadow, Text, Arrange, Swatches, Document, Color adjust.
3. SF Symbols pass; String Catalog migration; dark mode.

Gate: every legacy feature not listed under D7 is reachable on iPad. From here, layout iteration is SwiftUI-only work.

### Phase 5: Formats and exchange (M)

1. SVG import and export, SVGZ.
2. PNG, JPEG, PDF export; share; print; save to Photos.
3. Photo import, drag and drop in and out, paste images.
4. Clipboard: v2 fragment, plus SVG and PNG representations for other apps.
5. Quick Look preview extension.

Gate: SVG round-trip tests pass; all export types open correctly in Preview and a browser.

### Phase 6: Mac interface (M)

1. Sidebar, inspector, toolbar composition from the shared sections.
2. Menu bar from `CommandRegistry`; shortcuts; context menus.
3. Pointer behaviors: hover highlights, cursors per tool, space-drag pan.
4. Multiple windows; window restoration.

Gate: every command reachable from menu and shortcut; full drawing session possible without touching iPad.

### Phase 7: Hardening (M)

1. Pencil: hover preview, double-tap, squeeze, predicted touches for freehand.
2. Stress documents of 10,000 and 100,000 paths; Instruments passes for time and memory.
3. Accessibility: VoiceOver labels on all controls, Dynamic Type in panels, keyboard navigation.
4. Remove `Legacy/` once parity checklist is signed off. Keep `Fixtures/`. (Done 2026-12-29; the old app is in the history at `4b649e2`.)

Gate: all targets in section 8 met on device; beta build.

---

## 10. Risks

| Risk | Mitigation |
|---|---|
| `CGPath` boolean output differs in quality from livarot (extra nodes, lost curves) | Oracle comparison in Phase 3 step 8. Fallback: wrap livarot behind the same protocol. Its files carry no license header, so confirm terms before shipping it |
| Legacy tool behavior has no spec | Legacy app stays runnable through Phase 6 as the reference |
| Text layout differences shift glyphs versus goldens | Compare text fixtures separately with a looser tolerance; check bounds numerically |
| Value-type tree mutation cost on very large layers | Measured in Phase 3 step 1 with the 100,000-path document; fallback is chunked element storage inside `Layer` |
| Lifted-selection compositing wrong with blend modes | Explicit fallback path in design; fixture per blend mode |
| Legacy archive quirks on macOS | Import tests run on both platforms from Phase 1 |

---

## Appendix A: legacy archive keys

Constant names as used in the `encode`/`decode` calls. Phase 1 step 3 resolves each constant to its string value.

| Class | Keys |
|---|---|
| `WDDrawing` | `WDDimensionsKey`, `WDLayersKey`, `WDActiveLayerKey`, `WDSettingsKey`, `WDImageDatasKey`; file root also holds `WDDrawingKey`, `WDThumbnailKey` |
| `WDLayer` | `WDElementsKey`, `WDNameKey`, `WDVisibleKey`, `WDLockedKey`, `WDOpacityKey`, `WDHighlightColorKey`, `WDDrawingKey` |
| `WDElement` | `WDObjectOpacityKey`, `WDBlendModeKey`, `WDShadowKey`, `WDLayerKey`, `WDGroupKey` |
| `WDStylable` | `WDFillKey`, `WDFillTransformKey`, `WDStrokeKey`, `WDMaskedElementsKey` |
| `WDAbstractPath` | `WDFillRuleKey` |
| `WDPath` | `WDNodesKey`, `WDClosedKey`, `WDReversedPathKey`, `WDSuperpathKey` |
| `WDCompoundPath` | `WDSubpathsKey` |
| `WDBezierNode` | `WDPointArrayKey` |
| `WDText` | `WDTextKey`, `WDFontNameKey`, `WDFontSizeKey`, `WDAlignmentKey`, `WDWidthKey`, `WDTransformKey` |
| `WDTextPath` | `WDTextKey`, `WDFontNameKey`, `WDFontSizeKey`, `WDTextPathAlignmentKey`, `WDTextPathStartOffsetKey`, `WDTransformKey` |
| `WDImage` | `WDImageDataKey`, `WDTransformKey` |
| `WDImageData` | `WDDataKey` |
| `WDGroup` | `WDGroupElements` |
| `WDColor` | `WDHueKey`, `WDSaturationKey`, `WDBrightnessKey`, `WDAlphaKey` |
| `WDGradient` | `WDGradientTypeKey`, `WDGradientStopsKey` |
| `WDGradientStop` | `WDStopColorKey`, `WDStopRatioKey` |
| `WDFillTransform` | `WDFillTransformStartKey`, `WDFillTransformEndKey`, `WDFillTransformTransformKey` |
| `WDShadow` | `WDShadowColorKey`, `WDShadowRadiusKey`, `WDShadowOffsetKey`, `WDShadowAngleKey` |
| `WDStrokeStyle` | `WDWeightKey`, `WDCapKey`, `WDJoinKey`, `WDColorKey`, `WDDashPatternKey`, `WDStartArrowKey`, `WDEndArrowKey` |
