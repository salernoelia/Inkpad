// swift-tools-version: 6.2
import PackageDescription

// As in LibrePathCore: drawing the canvas unoptimised is too slow to work with.
let optimised: [SwiftSetting] = [.unsafeFlags(["-O"], .when(configuration: .debug))]

let package = Package(
    name: "LibrePathPlatform",
    platforms: [.iOS(.v26), .macOS(.v26)],
    products: [
        .library(name: "InkCoreGraphics", targets: ["InkCoreGraphics"]),
        .library(name: "InkLegacyImport", targets: ["InkLegacyImport"]),
        .library(name: "InkCanvas", targets: ["InkCanvas"]),
        .library(name: "InkFiles", targets: ["InkFiles"]),
        .executable(name: "librepath-render", targets: ["librepath-render"]),
    ],
    dependencies: [
        .package(path: "../LibrePathCore"),
    ],
    targets: [
        .target(name: "InkCoreGraphics", dependencies: [
            .product(name: "InkGeometry", package: "LibrePathCore"),
            .product(name: "InkModel", package: "LibrePathCore"),
            .product(name: "InkFormats", package: "LibrePathCore"),
            .product(name: "InkTrace", package: "LibrePathCore"),
        ], swiftSettings: optimised),
        .target(name: "InkLegacyImport", dependencies: [
            .product(name: "InkGeometry", package: "LibrePathCore"),
            .product(name: "InkModel", package: "LibrePathCore"),
        ]),
        .target(name: "InkCanvas", dependencies: [
            "InkCoreGraphics",
            .product(name: "InkGeometry", package: "LibrePathCore"),
            .product(name: "InkModel", package: "LibrePathCore"),
            .product(name: "InkEditing", package: "LibrePathCore"),
        ], swiftSettings: optimised),
        .target(name: "InkFiles", dependencies: [
            "InkCoreGraphics", "InkLegacyImport",
            .product(name: "InkFormats", package: "LibrePathCore"),
            .product(name: "InkGeometry", package: "LibrePathCore"),
            .product(name: "InkModel", package: "LibrePathCore"),
        ], swiftSettings: optimised),
        .executableTarget(name: "librepath-render", dependencies: ["InkFiles", "InkCoreGraphics"]),
        .testTarget(name: "InkCoreGraphicsTests", dependencies: [
            "InkCoreGraphics", "InkLegacyImport", .product(name: "InkEditing", package: "LibrePathCore"),
        ]),
        .testTarget(name: "InkLegacyImportTests", dependencies: ["InkLegacyImport"]),
        .testTarget(name: "InkCanvasTests", dependencies: ["InkCanvas", "InkFiles"]),
        .testTarget(name: "InkFilesTests", dependencies: ["InkFiles", "InkCoreGraphics"]),
        .testTarget(name: "PerformanceTests", dependencies: ["InkFiles", "InkCoreGraphics", "InkCanvas"]),
    ],
    swiftLanguageModes: [.v6]
)
