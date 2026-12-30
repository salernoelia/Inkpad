// swift-tools-version: 6.2
import PackageDescription

// LibrePathCore is deliberately free of Apple UI and graphics frameworks so that it
// can be built on other platforms. Only the standard library and Foundation.
// Drawing and tracing are loops over thousands of points. Unoptimised they are 10 to 70 times
// slower, too slow to work with, so these modules are optimised in debug builds too.
// Remove this to step through them in the debugger.
let optimised: [SwiftSetting] = [.unsafeFlags(["-O"], .when(configuration: .debug))]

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
        .target(name: "InkGeometry", swiftSettings: optimised),
        .target(name: "InkModel", dependencies: ["InkGeometry"], swiftSettings: optimised),
        .target(name: "InkTrace", dependencies: ["InkGeometry"], swiftSettings: optimised),
        .target(name: "InkEditing", dependencies: ["InkGeometry", "InkModel", "InkTrace"], swiftSettings: optimised),
        .target(name: "InkFormats", dependencies: ["InkGeometry", "InkModel"], swiftSettings: optimised),
        .testTarget(name: "InkGeometryTests", dependencies: ["InkGeometry"]),
        .testTarget(name: "InkModelTests", dependencies: ["InkModel"]),
        .testTarget(name: "InkTraceTests", dependencies: ["InkTrace"]),
        .testTarget(name: "InkEditingTests", dependencies: ["InkEditing"]),
        .testTarget(name: "InkFormatsTests", dependencies: ["InkFormats"]),
    ],
    swiftLanguageModes: [.v6]
)
