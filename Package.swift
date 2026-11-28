// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Snipshot",
    platforms: [.macOS(.v14)],
    targets: [
        // Logic without a user interface: capture geometry, drawing, uploading, recording and settings.
        .target(name: "SnipshotCore"),
        // The app. macOS draws an app in its current style, Liquid Glass included, only when the app says it
        // was built with a recent SDK. Without this the linker records the oldest system supported.
        .executableTarget(name: "Snipshot", dependencies: ["SnipshotCore"], linkerSettings: [
            .unsafeFlags(["-Xlinker", "-platform_version", "-Xlinker", "macos", "-Xlinker", "14.0", "-Xlinker", "27.0"])
        ]),
        .testTarget(name: "SnipshotCoreTests", dependencies: ["SnipshotCore"])
    ]
)
