import InkEditing
import SwiftUI

/// Buttons for a list of commands, for use in menus and toolbars.
struct CommandButtons: View {
    let commands: [AppCommand]
    let model: EditorModel?
    var withShortcuts = false

    var body: some View {
        ForEach(commands) { command in
            Group {
                if let isOn = command.isOn {
                    Toggle(isOn: Binding(get: { model.map(isOn) ?? false },
                                         set: { _ in if let model { command.perform(model) } })) { label(command) }
                } else {
                    Button { if let model { command.perform(model) } } label: { label(command) }
                }
            }
            .keyboardShortcut(withShortcuts ? command.shortcut : nil)
            .help(command.use.map { Text($0) } ?? Text(verbatim: ""))
            .disabled(model.map { !command.isEnabled($0) } ?? true)
        }
    }

    private func label(_ command: AppCommand) -> some View {
        Label { Text(command.title) } icon: { Image(systemName: command.symbol) }
    }
}

/// Groups of commands, separated, as one menu.
struct CommandMenuContent: View {
    let groups: [[AppCommand]]
    let model: EditorModel?
    var withShortcuts = false

    var body: some View {
        ForEach(Array(groups.enumerated()), id: \.offset) { index, group in
            if index > 0 { Divider() }
            CommandButtons(commands: group, model: model, withShortcuts: withShortcuts)
        }
    }
}

/// A menu as the editor lays it out: what applies now, and its own menus.
struct ActionMenuContent: View {
    let menu: ActionMenu
    let model: EditorModel

    var body: some View {
        let groups = model.observe { $0.sections(of: menu) }.map(CommandRegistry.make)
        CommandMenuContent(groups: groups, model: model)
        let submenus = menu.submenus.filter { submenu in model.observe { $0.offers(submenu) } }
        if !submenus.isEmpty {
            Divider()
            ForEach(submenus, id: \.self) { submenu in
                Menu {
                    // Erased, as a view cannot be typed in terms of itself.
                    AnyView(ActionMenuContent(menu: submenu, model: model))
                } label: {
                    Label {
                        Text(submenu.title)
                    } icon: {
                        Image(systemName: submenu.symbol)
                    }
                }
                .help(submenu.use)
            }
        }
    }
}

extension ActionMenu {
    var title: LocalizedStringResource {
        switch self {
        case .objectBar, .pathBar, .pointBar, .context: "Actions"
        case .arrange: "Arrange"
        case .more, .pointMore, .overflow: "More"
        case .path: "Path"
        case .text: "Text"
        case .color: "Color"
        case .effects: "Effects"
        case .pointArrange: "Align"
        case .add: "Add"
        }
    }

    var symbol: String {
        switch self {
        case .objectBar, .pathBar, .pointBar, .context, .more, .pointMore, .overflow: "ellipsis"
        case .arrange: "square.3.layers.3d"
        case .path: "point.topleft.down.to.point.bottomright.curvepath"
        case .text: "textformat"
        case .color: "paintpalette"
        case .effects: "flag"
        case .pointArrange: "align.horizontal.left"
        case .add: "plus"
        }
    }
}

extension ActionMenu {
    var use: LocalizedStringResource {
        switch self {
        case .objectBar: "Bar above the selected objects with the most common actions"
        case .pathBar: "Bar for the paths being edited with Point Select"
        case .pointBar: "Bar above the picked points, for curves, corners and joins"
        case .arrange: "Stacking order, alignment and distribution of the selection"
        case .more: "Less common actions for paths, text, effects and colors"
        case .path: "Subdivides, simplifies, joins and reverses the selected paths"
        case .text: "Edits and outlines the selected text"
        case .color: "Blends and adjusts the colors of the selection"
        case .effects: "Copies, pastes, applies and clears the effects of the selection"
        case .pointArrange: "Aligns and distributes the picked points"
        case .pointMore: "Selects, simplifies, subdivides and reverses the picked points"
        case .overflow: "Selection commands in the navigation bar"
        case .add: "Adds the clipboard contents to the drawing"
        case .context: "Menu on right click over the canvas, with the most common actions"
        }
    }
}

enum CommandGroups {
    @MainActor static var object: [[AppCommand]] {
        [CommandRegistry.duplication, CommandRegistry.object]
    }

    @MainActor static var arrange: [[AppCommand]] {
        [CommandRegistry.stacking, CommandRegistry.alignment, CommandRegistry.distribution]
    }

    @MainActor static var path: [[AppCommand]] {
        [CommandRegistry.path, CommandRegistry.booleans, CommandRegistry.text]
    }

    @MainActor static var color: [[AppCommand]] { [CommandRegistry.color] }
}

/// The tooltips of the controls that are not commands.
extension Tip {
    static let zoomMenu = Tip("Zoom",
        "Sets how large the drawing appears on screen")
    static let viewMenu = Tip("View Options",
        "Shows or hides the grid, rulers, guides and snapping")
    static let importButton = Tip("Import",
        "Brings a picture or drawing into the document")
    static let exportButton = Tip("Export",
        "Saves the drawing as a file in another format")
    static let layersPanel = Tip("Layers",
        "Shows the layers with their order, visibility and locking")
    static let inspectorPanel = Tip("Inspector",
        "Shows and changes the properties of the selection")
    static let apply = Tip("Apply",
        "Keeps the changes and leaves this mode")
    static let cancel = Tip("Cancel",
        "Discards the changes and leaves this mode")
    static let done = Tip("Done",
        "Ends the editing and keeps the result")
    static let cornerRadius = Tip("Corner Radius",
        "Rounds the corners of new rectangles")
    static let polygonSides = Tip("Sides",
        "Sets the number of sides of a new polygon")
    static let starPoints = Tip("Points",
        "Sets the number of points of a new star")
    static let starInnerRadius = Tip("Inner Radius",
        "Sets how deep the valleys between a star's points reach")
    static let spiralDecay = Tip("Decay",
        "Sets how much the spiral shrinks with each quarter turn")
    static let eraserSize = Tip("Size",
        "Sets the width of the eraser")
    static let smoothing = Tip("Smoothing",
        "Sets how far a freehand line is smoothed out")
    static let widthEven = Tip("Even width",
        "Draws the line with the same width all along")
    static let widthPressure = Tip("Width follows pressure",
        "Makes the line wider where the stylus presses harder")
    static let widthSpeed = Tip("Width follows speed",
        "Makes the line thinner the faster the pointer moves")
    static let thinnest = Tip("Thinnest",
        "Sets how thin the line gets at its thinnest point")
    static let widthProfile = Tip("Width Profile",
        "Sets how wide the stroke is at points along its length")
    static let turnProfile = Tip("Turn around",
        "Reverses the width profile along the stroke")
    static let tracePreset = Tip("Preset",
        "Applies settings suited to a logo, sketch, photo or black and white")
    static let traceColors = Tip("Colors",
        "Sets how many colors the traced shapes use")
    static let traceDetail = Tip("Detail",
        "Sets how closely the shapes follow the details of the image")
    static let traceSmoothness = Tip("Smoothness",
        "Sets how smooth the outlines of the traced shapes are")
    static let traceSpecks = Tip("Ignore specks",
        "Leaves out tiny spots smaller than the chosen size in pixels")
    static let traceWhite = Tip("Leave out white",
        "Skips white areas, so that only the colored shapes remain")
    static let traceAbut = Tip("Edges meet",
        "Lets neighboring shapes share their edges without gaps")
    static let traceKeepImage = Tip("Keep the image",
        "Keeps the original picture in the drawing beside the shapes")
    static let traceCompare = Tip("Hold to compare",
        "Shows the original picture for as long as the button is held")
    static let tracePoints = Tip("Show points",
        "Shows the anchor points of the traced outlines as a preview")
    static let simplifyAmount = Tip("Amount",
        "Sets how far the points are reduced; the count shows the result")
    static let keepCorners = Tip("Keep corners",
        "Keeps sharp corners while the curves are simplified")
    static let joinAreas = Tip("Join areas",
        "Joins the areas you drag over into one shape")
    static let removeAreas = Tip("Remove areas",
        "Takes the areas you drag over out of the drawing")
    static let joinAll = Tip("Join all",
        "Joins all areas of the overlapping shapes at once")
    static let guideMargins = Tip("Margins",
        "Sets how far the guides sit from the page edges")
    static let guideColumns = Tip("Columns",
        "Sets how many columns of guides the page gets")
    static let guideRows = Tip("Rows",
        "Sets how many rows of guides the page gets")
    static let guideGutter = Tip("Gutter",
        "Sets the space between neighboring columns and rows")
    static let guideCenterLines = Tip("Center Lines",
        "Adds guides through the middle of the page")
    static let guideReplace = Tip("Replace Guides",
        "Removes the guides already on the page before applying the layout")
    static let mirrorMode = Tip("Mirror",
        "Reflects the drawing across a line")
    static let rotateMode = Tip("Rotate",
        "Repeats the drawing around a center point")
    static let kaleidoscope = Tip("Kaleidoscope",
        "Combines mirroring and rotation around a center point")
    static let replicaCopies = Tip("Copies",
        "Sets how many copies the mirror or repeat makes")
    static let joinHalves = Tip("Join halves",
        "Joins the two mirrored halves where they meet")
    static let repeatGrid = Tip("Grid",
        "Repeats the object in rows and columns")
    static let repeatRadial = Tip("Radial",
        "Repeats the object around a circle")
    static let repeatColumns = Tip("Columns",
        "Sets how many copies sit side by side")
    static let repeatRows = Tip("Rows",
        "Sets how many copies sit one above the other")
    static let staggerRows = Tip("Stagger rows",
        "Offsets every other row by half a step")
    static let keepLinked = Tip("Keep copies linked",
        "Updates all copies when the original changes")
    static let patternLayout = Tip("Layout",
        "Sets how the tiles are arranged: grid, brick, hex or mirrored")
    static let patternSize = Tip("Size",
        "Sets how large each tile is drawn")
    static let patternAngle = Tip("Angle",
        "Turns the pattern around its origin")
    static let patternSpacing = Tip("Spacing",
        "Sets the gap between neighboring tiles")
    static let scatter = Tip("Scatter",
        "Varies the position, size and turn of the tiles at random")
    static let duplicatePattern = Tip("Duplicate",
        "Makes a copy of the pattern that can be changed on its own")
    static let editTile = Tip("Edit tile",
        "Opens the tile on its own to change its artwork")
    static let scatterReset = Tip("Reset",
        "Removes the random variation from the tiles")
    static let scatterShuffle = Tip("Shuffle",
        "Picks a new random arrangement of the tiles")
    static let bendTiles = Tip("Bend tiles",
        "Bends each tile to follow the curve of the line")
    static let keepShape = Tip("Keep shape",
        "Keeps each tile's shape and only places it along the line")
    static let turnWithPath = Tip("Turn with path",
        "Turns each tile to follow the direction of the path")
    static let fitCorners = Tip("Fit between corners",
        "Stops the tiles at corners so that they fit between them")
    static let otherSideUp = Tip("Other side up",
        "Flips the tiles over to their other side")
    static let brushSpacing = Tip("Spacing",
        "Sets the gap between the tiles along the line")
    static let brushOffset = Tip("Offset",
        "Sets how far the tiles are shifted along the line")
    static let warpBend = Tip("Bend",
        "Sets how strongly the object is bent")
    static let warpDirection = Tip("Direction",
        "Switches the bend between horizontal and vertical")
    static let convertToMesh = Tip("Convert to Mesh",
        "Turns the warped object into a mesh you can pull by hand")
    static let meshColumns = Tip("Columns",
        "Sets how many columns the mesh has")
    static let meshRows = Tip("Rows",
        "Sets how many rows the mesh has")
    static let twirlAngle = Tip("Angle",
        "Sets how far the object is twisted around its center")
    static let puckerAmount = Tip("Amount",
        "Sets how far the object is pulled in or pushed out")
    static let roundRadius = Tip("Corner Radius",
        "Sets how much the corners of the path are rounded")
    static let zigzagSize = Tip("Size",
        "Sets how far the edge zigzags in and out")
    static let zigzagRidges = Tip("Ridges",
        "Sets how many peaks the zigzag has along each edge")
    static let zigzagSmooth = Tip("Smooth",
        "Rounds the zigzag peaks into waves")
    static let roughenSize = Tip("Size",
        "Sets how far the edges are displaced at random")
    static let roughenDetail = Tip("Detail",
        "Sets how many irregular points the edges get")
    static let effectShuffle = Tip("Shuffle",
        "Creates a new random result with the same settings")
    static let tweakHorizontal = Tip("Horizontal",
        "Sets how far points move sideways at random")
    static let tweakVertical = Tip("Vertical",
        "Sets how far points move up or down at random")
    static let offsetDistance = Tip("Distance",
        "Sets how far the outline moves out, or in when negative")
    static let distortStroke = Tip("Distort stroke",
        "Lets the effects also distort the outline of the stroke")
    static let effectKind = Tip("Effect",
        "Chooses which kind of effect the object gets")
    static let stopMirroring = Tip("Stop mirroring",
        "Removes the mirror line, so new drawing is no longer mirrored")
    static let gradientDeleteStop = Tip("Delete Stop",
        "Removes the selected color stop from the gradient")
    static let gradientReverse = Tip("Reverse",
        "Swaps the start and end colors of the gradient")
    static let gradientDistribute = Tip("Distribute",
        "Spaces the color stops of the gradient evenly")
    static let makePattern = Tip("Make pattern from selection",
        "Turns the selection into a tile for pattern fills")
    static let strokeWidth = Tip("Width",
        "Sets the thickness of the stroke")
    static let dashStyle = Tip("Dashes",
        "Chooses a solid, dotted or dashed line pattern")
    static let dashLength = Tip("Dash",
        "Sets the length of each dash")
    static let gapLength = Tip("Gap",
        "Sets the space between the dashes")
    static let arrowStart = Tip("Start",
        "Chooses an arrowhead for the start of the line")
    static let arrowEnd = Tip("End",
        "Chooses an arrowhead for the end of the line")
    static let opacity = Tip("Opacity",
        "Sets how see-through the object is")
    static let blendMode = Tip("Blend Mode",
        "Sets how the object's colors mix with what lies beneath")
    static let shadow = Tip("Shadow",
        "Adds a shadow behind the object")
    static let shadowColor = Tip("Color",
        "Sets the color of the shadow")
    static let shadowAngle = Tip("Angle",
        "Sets the direction in which the shadow falls")
    static let shadowOffset = Tip("Offset",
        "Sets how far the shadow is moved from the object")
    static let shadowBlur = Tip("Blur",
        "Sets how soft the edge of the shadow is")
    static let font = Tip("Font",
        "Chooses the typeface of the selected text")
    static let fontStyle = Tip("Style",
        "Chooses bold, italic or another weight of the typeface")
    static let fontSize = Tip("Size",
        "Sets the size of the text")
    static let frameX = Tip("X",
        "Sets the horizontal position of the selection's frame")
    static let frameY = Tip("Y",
        "Sets the vertical position of the selection's frame")
    static let frameW = Tip("Width",
        "Sets the width of the selection's frame")
    static let frameH = Tip("Height",
        "Sets the height of the selection's frame")
    static let applyEffects = Tip("Apply Effects",
        "Writes effects and linked mirrors or repeats into real objects for good")
    static let addEffect = Tip("Add Effect",
        "Adds another effect on top of the object's existing effects")
    static let effectVisibility = Tip("Show or hide effect",
        "Turns this effect on or off without removing it")
    static let layerBlend = Tip("Blend Mode",
        "Sets how the colors of the layer mix with the layers beneath")
    static let layerOpacity = Tip("Opacity",
        "Sets how see-through the whole layer is")
    static let moveToLayer = Tip("Move Selection Here",
        "Moves the selected objects onto this layer and keeps their order")
    static let addLayer = Tip("Add Layer",
        "Adds a new, empty layer to the drawing")
    static let colorWheel = Tip("Color wheel",
        "Picks a color by its hue and saturation")
    static let colorOpacity = Tip("Opacity",
        "Sets how transparent the chosen color is")
    static let previousColor = Tip("Previous color",
        "Goes back to the color used before the current one")
    static let addSwatch = Tip("Add Swatch",
        "Saves the current color as a swatch to reuse")
    static let saveGradient = Tip("Save Gradient",
        "Saves the current gradient to reuse on other objects")
    static let leaveGroup = Tip("Back",
        "Steps out of this group to the one around it")
    static let documentSettings = Tip("Document Settings…",
        "Sets the size, units, grid and snapping of this drawing")
    static let scatterAngle = Tip("Angle",
        "Turns each tile by a random amount")
    static let scatterSize = Tip("Size",
        "Makes the tiles differ in size")
    static let scatterPosition = Tip("Position",
        "Moves the tiles off their places at random")
    static let scatterNoise = Tip("Noise size",
        "Sets how widely neighboring tiles vary together")
    static let hexColor = Tip("Hex",
        "Type a color as a hex code")
    static let swatch = Tip("Swatch",
        "Applies this color")
    static let savedSwatch = Tip("Swatch",
        "Applies this color; right-click to remove it")
    static let savedGradient = Tip("Saved gradient",
        "Applies this gradient; right-click to remove it")
    static let patternColor = Tip("Color",
        "Changes this color on every shape with the pattern")
    static let patternSwatch = Tip("Pattern",
        "Fills with this pattern; right-click to edit it")
    static let fillNone = Tip("None",
        "Leaves the inside empty")
    static let fillColor = Tip("Color",
        "Fills with a single color")
    static let fillGradient = Tip("Gradient",
        "Fills with colors that blend into each other")
    static let fillPattern = Tip("Pattern",
        "Fills with a repeating tile")
    static let strokeNone = Tip("None",
        "Draws no outline")
    static let strokeColor = Tip("Color",
        "Draws the outline in a single color")
    static let strokePattern = Tip("Pattern",
        "Lays a repeating tile along the line")
    static let strokeStyle = Tip("Style",
        "Sets ends, corners, dashes and arrowheads")
    static let gradientLinear = Tip("Linear",
        "Blends the colors along a straight line")
    static let gradientRadial = Tip("Radial",
        "Blends the colors outward from a center")
    static let gradientBar = Tip("Gradient",
        "Click to add a color stop; drag a stop to move it")
    static let capButt = Tip("Butt",
        "Ends the line exactly at its last point")
    static let capRound = Tip("Round",
        "Rounds off the ends beyond the last point")
    static let capSquare = Tip("Square",
        "Extends the ends flat beyond the last point")
    static let joinMiter = Tip("Miter",
        "Extends the corners to a sharp point")
    static let joinRound = Tip("Round",
        "Rounds the corners off")
    static let joinBevel = Tip("Bevel",
        "Cuts the corners flat")
    static let textLeft = Tip("Left",
        "Aligns the lines to the left")
    static let textCenter = Tip("Center",
        "Centers the lines")
    static let textRight = Tip("Right",
        "Aligns the lines to the right")
    static let warpPreset = Tip("Warp",
        "Bends the object into this shape")
    static let effectPreset = Tip("Effect",
        "Adds this effect to the object")
    static let effectRow = Tip("Effect",
        "Click to adjust it on the canvas; drag to reorder")
    static let unlockLayer = Tip("Unlock layer",
        "Lets the layer be edited again")
    static let layerVisibility = Tip("Show or hide layer",
        "Hides the layer or brings it back")
    static let layerRow = Tip("Layer",
        "Click to draw on it; double-click to rename")
    static let appearance = Tip("Appearance",
        "Light, dark, or whatever your Mac is using")
    static let showWelcome = Tip("Welcome window",
        "Shows the welcome window whenever LibrePath opens")
    static let showActionBar = Tip("Actions beside the selection",
        "Shows a small bar of quick actions beside the selection")
    static let askForSize = Tip("Ask for the size",
        "Ask for the page size each time you start a new drawing")
    static let pagePreset = Tip("Presets",
        "Picks a standard page size such as A4 or Letter")
    static let orientation = Tip("Orientation",
        "Sets the page to portrait or landscape")
    static let pageWidth = Tip("Width",
        "Sets how wide the page is")
    static let pageHeight = Tip("Height",
        "Sets how tall the page is")
    static let units = Tip("Units",
        "Chooses the units used for measurements in this drawing")
    static let rulers = Tip("Rulers",
        "Shows rulers along the top and left edges of the canvas")
    static let grid = Tip("Grid",
        "Shows a grid over the page to help line things up")
    static let dynamicGuides = Tip("Dynamic Guides",
        "Shows alignment lines while you drag objects")
    static let snapPoints = Tip("Snap to Points",
        "Dragged objects jump to nearby anchor points")
    static let snapEdges = Tip("Snap to Edges",
        "Dragged objects jump to nearby edges")
    static let snapGrid = Tip("Snap to Grid",
        "Dragged objects jump to the nearest grid line")
    static let scaleArtwork = Tip("Scale Artwork",
        "Resizes the drawing along with the page when its size changes")
    static let swapSize = Tip("Swap Width and Height",
        "Swaps the page width and height")
    static let gridSpacing = Tip("Grid Spacing",
        "Sets how far apart the grid lines are")
    static let showGuides = Tip("Show Guides",
        "Shows or hides the guides you have placed on the rulers")
    static let outlineMode = Tip("Outline Mode",
        "Shows only outlines, without fills or effects")
    static let isolateLayer = Tip("Isolate Active Layer",
        "Dims the other layers and keeps them from being edited")
    static let createDrawing = Tip("Create",
        "Creates the new drawing with this page size")
    static let hue = Tip("Hue",
        "Shifts the colour hue of the selection around the wheel")
    static let saturation = Tip("Saturation",
        "Makes the selection's colours more vivid or greyer")
    static let brightness = Tip("Brightness",
        "Makes the selection's colours lighter or darker")
    static let red = Tip("Red",
        "Adds or removes red in the selection's colours")
    static let green = Tip("Green",
        "Adds or removes green in the selection's colours")
    static let blue = Tip("Blue",
        "Adds or removes blue in the selection's colours")
    static let adjustStroke = Tip("Stroke",
        "Applies the colour change to outlines and strokes")
    static let adjustFill = Tip("Fill",
        "Applies the colour change to fills")
    static let adjustShadow = Tip("Shadow",
        "Applies the colour change to shadows")
    static let exportContent = Tip("Content",
        "Exports the whole page, only the selection, or one layer")
    static let exportLayer = Tip("Layer",
        "Chooses which layer to export")
    static let exportFormat = Tip("Format",
        "Chooses a file format such as PNG, SVG or PDF")
    static let exportScale = Tip("Scale",
        "Sets the pixel size multiplier for raster images")
    static let exportTrim = Tip("Trim to Artboard",
        "On: export the page size. Off: fit to the exported content")
    static let exportShare = Tip("Share…",
        "Shares the export through the system share menu")
    static let exportPrint = Tip("Print…",
        "Prints what would be exported")
    static let exportSave = Tip("Export…",
        "Saves the export to a file on your Mac")
    static let welcomeNew = Tip("New Drawing",
        "Starts an empty drawing")
    static let welcomeOpen = Tip("Open…",
        "Opens an existing drawing from disk")
    static let openSample = Tip("Open Sample",
        "Opens a bundled example drawing to explore")
    static let importFile = Tip("Import Picture or Drawing…",
        "Places a picture or drawing into the current one")
    static let printDrawing = Tip("Print…",
        "Prints the current drawing")
    static let searchCommands = Tip("Search Tools and Actions…",
        "Finds any tool or action by typing its name")
}
