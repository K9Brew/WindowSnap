// swift-tools-version:5.9
//
// WindowSnap: a FancyZones / BentoBox-style window snapper for macOS.
// No third-party dependencies; system frameworks only.

import PackageDescription

let package = Package(
    name: "WindowSnap",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(name: "WindowSnap", targets: ["WindowSnap"])
    ],
    targets: [
        // Pure model + geometry code (Foundation/CoreGraphics only) so it can be unit tested.
        .target(
            name: "WindowSnapCore",
            path: "Sources/WindowSnapCore"
        ),
        // The menu-bar app: Accessibility window control, drag snapping, hotkeys, overlay, editor UI.
        .executableTarget(
            name: "WindowSnap",
            dependencies: ["WindowSnapCore"],
            path: "Sources/WindowSnap",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("Carbon"),
                .linkedFramework("ServiceManagement")
            ]
        ),
        // Uses Swift Testing (ships with Xcode 16+ and the Command Line Tools).
        // The Command Line Tools ship the Testing↔Foundation cross-import overlay without its
        // module interface, so cross-import overlays are disabled; these tests don't use it.
        .testTarget(
            name: "WindowSnapCoreTests",
            dependencies: ["WindowSnapCore"],
            path: "Tests/WindowSnapCoreTests",
            swiftSettings: [
                .unsafeFlags(["-Xfrontend", "-disable-cross-import-overlays"])
            ]
        )
    ]
)
