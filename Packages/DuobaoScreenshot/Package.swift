// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "DuobaoScreenshot",
    platforms: [
        .macOS("27.0")
    ],
    products: [
        .library(
            name: "DuobaoScreenshot",
            targets: ["DuobaoScreenshot"]
        )
    ],
    dependencies: [
        .package(path: "../DuobaoCore")
    ],
    targets: [
        .target(
            name: "DuobaoScreenshot",
            dependencies: ["DuobaoCore"],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .testTarget(
            name: "DuobaoScreenshotTests",
            dependencies: ["DuobaoScreenshot"],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        )
    ]
)
