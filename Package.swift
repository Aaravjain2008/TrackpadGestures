// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "TrackpadGestures",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(name: "TrackpadGestures", targets: ["TrackpadGesturesApp"]),
        .executable(name: "TrackpadGesturesTests", targets: ["TrackpadGesturesTests"])
    ],
    targets: [
        .target(
            name: "CMultitouchBridge",
            path: "Sources/CMultitouchBridge",
            publicHeadersPath: "include"
        ),
        .target(
            name: "TrackpadGesturesCore",
            path: "Sources/TrackpadGesturesCore"
        ),
        .executableTarget(
            name: "TrackpadGesturesApp",
            dependencies: ["TrackpadGesturesCore", "CMultitouchBridge"],
            path: "Sources/TrackpadGesturesApp",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("CoreAudio"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("IOKit"),
                .linkedFramework("UniformTypeIdentifiers")
            ]
        ),
        .executableTarget(
            name: "TrackpadGesturesTests",
            dependencies: ["TrackpadGesturesCore"],
            path: "Tests/TrackpadGesturesTests"
        )
    ]
)
