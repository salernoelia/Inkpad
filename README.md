<img src="Brand/icon.svg" width="72" alt="">

# LibrePath

A free vector drawing app for iPad and Mac.

LibrePath is a rewrite of [Inkpad](https://github.com/sprang/Inkpad) in Swift and SwiftUI. It aims to be:

- a complete illustration tool, not a sketchpad
- native on both devices: touch and Pencil on iPad, menus and shortcuts on the Mac
- smooth on drawings with thousands of shapes
- open: free software, standard export formats, no data collection

## What it does

- **Draw:** pen, brush, shapes, eraser, scissors, variable stroke width
- **Combine:** unite, intersect, subtract, exclude, shape builder, compound paths, masks
- **Color:** gradients edited on the canvas, pattern fills, swatches, blend modes, shadows
- **Effects:** warp, twirl, roughen, zigzag, offset and more, editable until you apply them
- **Repeat:** grid, radial and mirrored copies that update with the original
- **Text:** text boxes, text on a path, your own fonts, conversion to outlines
- **Trace:** turn images into paths
- **Arrange:** layers, groups, alignment, rulers, guides, grid, snapping

| | Formats |
| --- | --- |
| Open | LibrePath, Inkpad, SVG, SVGZ |
| Place | images, SVG, SVGZ, plain text |
| Export | SVG, SVGZ, PDF, PNG, JPEG |

## Build

Requires Xcode 26 or later, and runs on iPadOS 26 and macOS 26. Open `LibrePath.xcodeproj`, choose your own
development team and run the `LibrePath` scheme.

The project file is generated: change `project.yml`, then run `xcodegen generate`
([XcodeGen](https://github.com/yonaskolb/XcodeGen)).

| Path | Contents |
| --- | --- |
| `App`, `Extensions` | The app, thumbnails and Quick Look |
| `Packages/LibrePathCore` | Geometry, documents, editing, SVG and tracing, without Apple UI frameworks |
| `Packages/LibrePathPlatform` | Rendering, canvas, Inkpad import and the `librepath-render` command |
| `Fixtures/Goldens` | Reference files made with the original Inkpad |
| `docs/REWRITE_PLAN.md` | Design of the rewrite |

## Contribute

Pull requests are welcome. Run the tests before you open one:

```sh
Scripts/check.sh
```

There is no CI. To run the same checks before every push to `master`, turn on the hook once per clone:

```sh
git config core.hooksPath Scripts/hooks
```

## Origin and credits

- **Inkpad** was created by [Steve Sprang](https://github.com/sprang), who released it as open source.
- **Inkpad Libre** is [Ben Burton](https://github.com/baburton)'s continuation, available
  [on the App Store](https://apps.apple.com/app/inkpad-libre/id1522113334) and
  [on GitHub](https://github.com/baburton/Inkpad). LibrePath is forked from it.
- **LibrePath** is the rewrite by [Elia Salerno](https://github.com/salernoelia).

The original Objective-C code stays in this repository's history, last at commit
[`4b649e2`](https://github.com/salernoelia/librepath/tree/4b649e2).

**Inkpad contributors:**
[Scott Vachalek](https://github.com/svachalek) (SVG import),
[Joe Ricioppo](https://github.com/joericioppo) (Dropbox),
[Sam Green](https://github.com/samgreen),
[Alistair McMillan](https://github.com/alistairmcmillan),
[Oscar Rysdyk](https://github.com/32Beat),
[Matthew Rex Downham](http://www.mrexd.com/) (Inkpad icon)

**Inkpad translators:**
[Abduolkader Idriss](https://github.com/zaxf) (Arabic),
[Pillow Tse](https://github.com/xiezhhw) and [Zhang Yungui](https://github.com/rhcad) (Simplified Chinese),
[Yannick Loriot](https://github.com/YannickL) (French),
[Henry Wagler](https://github.com/number-six) (German),
[Carlo Gandolfi](https://github.com/cgand) (Italian),
[Akiji Tanaka](https://github.com/akiji) (Japanese),
Delfim Rodrigues (Portuguese),
Pedro Lovisoto (Brazilian Portuguese),
[Juan Casares](http://www.usablehack.com), [Miguel Dussán](https://github.com/migdus) and
[Ale Muñoz](https://github.com/bomberstudios) (Spanish),
[Ersen Tekin](https://github.com/ersentekin) (Turkish)

## License

[Mozilla Public License 2.0](LICENSE). If you distribute a modified version, on the App Store or elsewhere,
you must make its source available under the same license and tell people where to find it.
