LibrePath
======

LibrePath is a vector illustration app for the iPad and the Mac. It supports paths, compound paths, text, images, groups, masks, gradient fills, and an unlimited number of layers.

LibrePath was designed with performance in mind – it can easily handle drawings with hundreds to thousands of shapes without bogging down. Export your finished illustrations in a variety of formats, such as SVG or PDF.

Features:

* Very high performance. Select, scale and rotate hundreds of objects with zero lag.
* Create arbitrary bezier paths with the Pen tool.
* Create compound paths, masks and groups.
* Create text objects.
* Place photos from your albums.
* Boolean operators on paths (Unite, Intersect, Exclude, Subtract Front)
* Powerful scale and rotate tools.
* Gradient fills with interactive editing on canvas.
* Arbitrary stroke dash patterns.
* Swatch library.
* Unlimited layers per drawing.
* Rename, rearrange, delete, hide and lock layers.
* Adjust layer transparency.
* Snap to grid, points, and path edges.
* Isolate the active layer for easy editing.
* Export, share and print as SVG, SVGZ, PDF, PNG or JPEG.
* A touch and Pencil layout on iPad; menus, sidebars and shortcuts on the Mac.
* Opens Inkpad drawings (`.inkpad`).

LibrePath is a rewrite of Inkpad in Swift and SwiftUI. The original app is in the
history, last at commit `4b649e2`.

Inkpad was originally developed by Steve Sprang, and you can see his original repository at
[https://github.com/sprang/Inkpad](https://github.com/sprang/Inkpad).
Ben Burton is currently maintaining it [on the App Store](https://apps.apple.com/app/inkpad-libre/id1522113334).

Building
--------

Requires Xcode 26 or later (iPadOS 26 / macOS 26). Open `LibrePath.xcodeproj` and run the
`LibrePath` scheme. The project is generated from `project.yml` with
[XcodeGen](https://github.com/yonaskolb/XcodeGen); run `xcodegen generate` after changing it.
The bundle identifiers are placeholders and no development team is set: choose your own
before running on a device.

Repository layout:

| Path | Contents |
| --- | --- |
| `Packages/LibrePathCore` | Geometry, document model, editing tools and file formats. Swift and Foundation only, so that it can be ported. |
| `Packages/LibrePathPlatform` | Core Graphics rendering, the canvas, legacy import and the `librepath-render` tool. |
| `App`, `Extensions` | The SwiftUI app, thumbnails and Quick Look. |
| `Fixtures/Goldens` | Documents, renders and exports produced by the Objective-C app, used as test references. |
| `Legacy` | The Objective-C app, kept until the new one is signed off. |
| `docs/REWRITE_PLAN.md` | Design of the rewrite. |

Tests:

```sh
swift test --package-path Packages/LibrePathCore
swift test --package-path Packages/LibrePathPlatform
xcodebuild -project LibrePath.xcodeproj -scheme LibrePath -destination 'platform=macOS' test
```

Signing is set in `project.yml`. Without access to that team, add
`CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM=` to run locally.

Performance measurements (optimized build):

```sh
LIBREPATH_PERF=1 swift test --package-path Packages/LibrePathPlatform -c release -Xswiftc -enable-testing --filter Performance
```

Convert or render a drawing from the command line:

```sh
swift run --package-path Packages/LibrePathPlatform librepath-render --scale 2 drawing.inkpad drawing.png
```

License
-------

LibrePath is Free/Libre Open Source Software. It is distributed under the [Mozilla Public License v2.0](http://mozilla.org/MPL/2.0/).

Please do not submit unmodified (or trivially modified) versions of this application to the App Store.
The license grants both rights and responsibilities.
If you choose to clone and submit this application to the App Store,
*you are required to make this source code -- and any changes that you've made to it -- publicly available*.
You must also make it clear that the source code is available and provide a link to it.

I will ask Apple to pull any apps that do not comply. Please don't waste your time and mine.

Privacy Policy
--------------

This app does not collect any personal data.

How to Contribute
-----------------

Following Steve Sprang's original intentions, this is meant to be a community project.
I'd appreciate help with bug fixes, new features, localizations, testing, and other ideas,
and I encourage you to use the [GitHub issue tracker](https://github.com/baburton/Inkpad/issues) for this.

If you're taking on a big change, I'd be happy to discuss design ideas or answer questions before you get too far along.

Contributors
------------

* [Steve Sprang](https://github.com/sprang)
* [Scott Vachalek](https://github.com/svachalek) / SVG Import
* [Joe Ricioppo](https://github.com/joericioppo) / Initial Dropbox Integration
* [Sam Green](https://github.com/samgreen)
* [Alistair McMillan](https://github.com/alistairmcmillan)
* [Oscar Rysdyk](https://github.com/32Beat)
* [Ben Burton](https://github.com/baburton)

Localizations:

* [Carlo Gandolfi](https://github.com/cgand) / Italian
* [Miguel Dussán](https://github.com/migdus) / Spanish
* [Yannick Loriot](https://github.com/YannickL) / French
* [Ersen Tekin](https://github.com/ersentekin) / Turkish
* [Henry Wagler](https://github.com/number-six) / German
* [Delfim Rodrigues](http://asebenta.wordpress.com) / Portuguese
* Pedro Lovisoto / Brazilian Portuguese
* [Juan Casares](http://www.usablehack.com) / Spanish
* [Ale Muñoz](https://github.com/bomberstudios) / Spanish
* [Pillow Tse](https://github.com/xiezhhw), [Zhang Yungui](https://github.com/rhcad) / Chinese Simplified
* [Akiji Tanaka](https://github.com/akiji) / Japanese
* [Abduolkader Idriss](https://github.com/zaxf) / Arabic

App Icon:

* [Matthew Rex Downham](http://www.mrexd.com/)
