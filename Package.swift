// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "LightPad",
    platforms: [
        .macOS("15.0")
    ],
    products: [
        .executable(name: "LightPad", targets: ["LightPad"])
    ],
    targets: [
        .executableTarget(
            name: "LightPad",
            path: "Sources/LightPad",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("Carbon"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("ScreenCaptureKit")
            ]
        ),
        .testTarget(
            name: "LightPadTests",
            dependencies: ["LightPad"]
        )
    ]
)
