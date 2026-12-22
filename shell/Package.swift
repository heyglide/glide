// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Glide",
    platforms: [.macOS("26.0")],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.11.0"),
    ],
    targets: [
        .target(name: "CGlideCore", path: "Sources/CGlideCore"),
        .executableTarget(
            name: "Glide",
            dependencies: ["CGlideCore", .product(name: "Sparkle", package: "Sparkle")],
            path: "Sources/Glide",
            swiftSettings: [.swiftLanguageMode(.v5)],
            linkerSettings: [
                .unsafeFlags(["-L", "../core/target/release"]),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("Security"),
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("Speech"),
                .linkedFramework("Carbon"),
                .unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"]),
            ]
        ),
    ]
)
