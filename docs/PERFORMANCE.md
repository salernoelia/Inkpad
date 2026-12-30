# Performance work, December 2026

Measured on `performance.librepath`: 36 compound paths in 2 groups, 15,048 contours, 96,444 nodes,
17 MB of JSON inside a 4 MB file. Release build, 16-core Apple silicon Mac, best of two or three
runs. The benchmark drives the real `CanvasController` without a window, so it measures everything
the app does on the CPU but not what the render server does afterwards.

Run it with:

```bash
cd Packages/LibrePathPlatform && LIBREPATH_PERF=1 LIBREPATH_PERF_DOC=~/Desktop/performance.librepath swift test -c release -Xswiftc -enable-testing --filter "DocumentPerformance|FreehandPerformance" 2>&1 | grep DOCPERF
```

## Results

Milliseconds.

| | Before | After | Faster |
|---|---:|---:|---:|
| Open | 490 | 44 | 11× |
| Save | 626 | 50 | 13× |
| Export SVG | 491 | 19 | 25× |
| Export PNG 1x | 19.7 | 4.8 | 4× |
| First display | 124 | 18 | 7× |
| Redraw all tiles | 121 | 9.5 | 13× |
| Redraw all tiles, zoomed 4x / 16x | 72 / 68 | 4.3 / 3.6 | 17× |
| Tap to select | 7.4 | 0.10 | 74× |
| First tap | 15.8 | 0.37 | 43× |
| Hover | 3.7 | 0.09 | 41× |
| Select all | 11.7 | 3.7 | 3× |
| Pan step, everything selected | 11.0 | 0.15 | 73× |
| Drag start, everything selected | 306 | 40 | 8× |
| Drag step | 35 | 1.7 | 21× |
| Drag end | 218 | 17 | 13× |
| Undo / redo a move of everything | 156 | 13 | 12× |
| Nudge the biggest object | 138 | 12 | 11× |
| Undo delete | 126 | 12 | 11× |
| Nudge one small part of a group | 39 * | 7.4 | 5× |

\* Measured after the rendering work but before the editing work; the line did not exist earlier.

Freehand, milliseconds per input sample at a given length of the stroke:

| | at 500 | at 3,000 | at 10,000 |
|---|---:|---:|---:|
| Line, finger — before | 0.15 | 3.8 | not measured |
| Line, finger — after | 0.009 | 0.009 | 0.008 |
| Line, pencil — before | 0.82 | 14.9 | not measured |
| Line, pencil — after | 0.030 | 0.028 | 0.029 |
| Filled, finger — before | 0.21 | 5.1 | not measured |
| Filled, finger — after | 0.009 | 0.011 | 0.010 |
| Filled, pencil — before | 1.11 | 16.4 | not measured |
| Filled, pencil — after | 0.030 | 0.029 | 0.031 |

Before, every sample cost more than the last, so a long stroke fell further and further behind a
Pencil that sends 240 samples a second. Now the cost does not depend on the length.

## What changed

### Files (`InkFormats`, `Zip.swift`)

- Most of opening and saving was Foundation's JSON coder walking 96,444 nodes one key at a time.
  Node arrays are now read and written by a scanner of their own (`NodeArrays.swift`), in parallel,
  and spliced into the JSON that Foundation makes for everything else. The bytes of `drawing.json`
  are identical to before, checked on 47 documents. Anything the scanner does not recognise falls
  back to Foundation for the whole file.
- Compression runs in parallel blocks, and checksums and decompression use zlib. The archive is
  0.13 % larger and still opens everywhere (`unzip -t` passes).
- SVG numbers and attribute escaping no longer go through `String(format:)`.

### Geometry and rendering (`InkGeometry`, `InkModel`, `InkCoreGraphics`, `InkCanvas`)

- A path remembers its bounds, shared by its copies and forgotten when it is edited. A copy moved or
  scaled without turning inherits them. Curve bounds no longer allocate.
- `Rect.union` and `Rect.bounding` are inlinable. Called from other modules they were running
  unspecialised, which showed up nearly everywhere.
- Core Graphics paths of large shapes are built once and found again by where their data lives,
  instead of once per tile.
- Tiles redraw side by side on all cores. A redraw predicted to take longer than 50 ms goes to the
  background and swaps in all at once, so an edit never appears tile by tile.
- Parts of a group that cannot reach a tile are left out of it.
- The picture of what is being dragged is drawn in parallel bands.

### Editing (`InkEditing`, `OverlayRenderer`)

- Selection outlines live in document coordinates in a layer of their own. Panning, zooming and
  dragging only move that layer; before, all 96,444 nodes were transformed and a new path built on
  every step.
- Bounds of the selection, the transform frame and what a drag covers come from remembered values.
- Changing one member of a group repaints that member's area, not the whole group's.
- Hit testing skips contours whose box the point is not in.

### Freehand (`LiveStroke.swift`, `LiveInk.swift`)

- All touches that arrive together, and the prediction, lead to one screen update instead of one
  each.
- A plain line (solid colour, optional solid fill, no dash, brush, shadow or mirroring) is painted
  as it grows: finished segments once into small bitmaps, the still-changing end into a small
  picture of its own, a fill as a shape layer underneath. Other styles keep the old full repaint,
  now once per event.
- The ink stays until the tiles show the committed stroke, so nothing flickers when the pen lifts.

### App (`App/Sources`)

- **Selection bar bug.** UIKit glass does not draw while it is translucent, so during the fade the
  icons and separators showed over the bare page and the glass popped in on the last frame. The bar
  now uses a `GlassFade` transition: the glass forms and dissolves the UIKit way while the contents
  fade on it. Checked frame by frame on an iPad simulator, light and dark. The notice pill got the
  same fix.
- The bar's buttons are no longer rebuilt on every pan step (146 button builds for one pan before,
  14 after), and the editor body no longer re-runs while panning with rulers on (14 runs before, 3
  after).
- The Mac toolbar's zoom label, the rulers switch and the straighten button follow zoom and rotation
  only, not every pan step.
- A layer thumbnail that finishes late no longer replaces a newer one.

## Two changes in behaviour

1. **Long pressure strokes keep their widths better.** A width profile holds at most 32 stops. The
   old reduction loosened its tolerance until the stops fitted, which on long strokes could leave
   two, and a line of even width. It now keeps the 32 stops that matter most. Strokes that fitted
   before come out exactly as before. This was needed because the live ink now shows the true
   widths, and a long stroke would otherwise visibly flatten when the pen lifts. A very long stroke
   can still change slightly at that moment; removing that entirely would mean raising the limit of
   32, which is a file format decision.
2. **The selection bar leaves when a finger goes down on empty canvas**, not when it lifts. Before,
   it first shrank to two buttons and then faded.

## How it was checked

- `Scripts/check.sh` passes: core tests, platform tests, Mac app tests, iPad build.
- New tests for every fast path: byte-identical files against the old writer, damaged and
  truncated input, bounds cache invalidation, culled against unculled tiles pixel for pixel, banded against
  single lift pictures, live ink against the full render, the committed stroke identical to before,
  tile batches, overlay lines.
- In the iPad simulator: drew a long stroke and watched it frame by frame, zoomed to about 6× with it
  selected, dragged it. Ink, outline and bar behaved.

## Not checked, and worth a look on a device

- Nothing was run on a real iPad or with a real Pencil. The parallel gains will be smaller on fewer
  cores. Pressure estimates are assumed to be refined within 60 samples.
- The Mac app was built and its tests pass, but it was not looked at; the bar fade there keeps
  AppKit's own behaviour.
- A full-screen scribble holds about 25–50 MB of ink bitmaps until the pen lifts. The path cache
  holds up to 600,000 nodes of built paths. Neither was measured on a device.
- Scale and rotate drags are tested for correctness but not timed.

## Tried and dropped

- Leaving out single contours of a compound path per tile: Core Graphics changed some pixels by
  1/255 when contours beside the tile were removed, and building a path per tile was slower than
  reusing the whole one.
- Skipping the transformed copies during a rigid drag: the drag step was already 1.7 ms without it,
  and every reader of the preview would have had to change.
