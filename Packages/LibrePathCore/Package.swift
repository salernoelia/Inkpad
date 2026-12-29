// swift-tools-version: 6.2
import PackageDescription

// LibrePathCore is deliberately free of Apple UI and graphics frameworks so that it
// can be built on other platforms. Only the standard library and Foundation.
let package = Package(
    name: "LibrePathCore",
    platforms: [.iOS(.v26), .macOS(.v26)],
    products: [
        .library(name: "InkGeometry", targets: ["InkGeometry"]),
        .library(name: "InkModel", targets: ["InkModel"]),
        .library(name: "InkTrace", targets: ["InkTrace"]),
        .library(name: "InkEditing", targets: ["InkEditing"]),
        .library(name: "InkFormats", targets: ["InkFormats"]),
    ],
    targets: [
        .target(name: "InkGeometry"),
        .target(name: "InkModel", dependencies: ["InkGeometry"]),
        .target(name: "InkTrace", dependencies: ["InkGeometry"]),
        .target(name: "InkEditing", dependencies: ["InkGeometry", "InkModel", "InkTrace"]),
        .target(name: "InkFormats", dependencies: ["InkGeometry", "InkModel"]),
        .testTarget(name: "InkGeometryTests", dependencies: ["InkGeometry"]),
        .testTarget(name: "InkModelTests", dependencies: ["InkModel"]),
        .testTarget(name: "InkTraceTests", dependencies: ["InkTrace"]),
        .testTarget(name: "InkEditingTests", dependencies: ["InkEditing"]),
        .testTarget(name: "InkFormatsTests", dependencies: ["InkFormats"]),
    ],
    swiftLanguageModes: [.v6]
)
