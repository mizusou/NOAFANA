// swift-tools-version: 6.1
import PackageDescription

let package = Package(
    name: "Notch",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "NotchCore", targets: ["NotchCore"]),
        .library(name: "NotchMediaBridge", type: .dynamic, targets: ["NotchMediaBridge"]),
        .executable(name: "Notch", targets: ["NotchApp"])
    ],
    targets: [
        .target(
            name: "NotchMediaBridge",
            path: "Sources/NotchMediaBridge",
            publicHeadersPath: "include",
            cSettings: [
                .unsafeFlags(["-fobjc-arc"])
            ],
            linkerSettings: [
                .linkedFramework("Foundation"),
                .linkedFramework("ImageIO"),
                .linkedFramework("CoreGraphics")
            ]
        ),
        .target(
            name: "NotchCore",
            path: "Sources/NotchCore",
            linkerSettings: [
                .linkedFramework("Accelerate"),
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("CoreAudio"),
                .linkedFramework("AudioToolbox"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("QuartzCore"),
                .linkedFramework("ServiceManagement")
            ]
        ),
        .executableTarget(
            name: "NotchApp",
            dependencies: ["NotchCore"],
            path: "Sources/NotchApp"
        ),
        .testTarget(
            name: "NotchCoreTests",
            dependencies: ["NotchCore"],
            path: "Tests/NotchCoreTests"
        )
    ]
)
