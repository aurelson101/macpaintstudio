// swift-tools-version:5.9
// MacPaint Studio — native macOS raster editor.
// Build: `swift build -c release`, bundle: `scripts/build_app.sh`.
import PackageDescription

let package = Package(
    name: "MacPaintStudio",
    defaultLocalization: "fr",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "MacPaintStudio", targets: ["MacPaintStudio"]),
        .library(name: "PaintCore", targets: ["PaintCore"]),
    ],
    targets: [
        // Pure engine: pixels, layers, history, fill, shapes, IO. No UI.
        .target(name: "PaintCore", path: "Sources/PaintCore"),
        // AppKit / SwiftUI application.
        .executableTarget(
            name: "MacPaintStudio",
            dependencies: ["PaintCore"],
            path: "Sources/MacPaintStudio",
            resources: [.process("Resources")]
        ),
        .testTarget(name: "PaintCoreTests", dependencies: ["PaintCore"], path: "Tests/PaintCoreTests"),
    ]
)
