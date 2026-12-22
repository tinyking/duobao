// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "DuobaoDownloader",
    platforms: [
        .macOS("27.0")
    ],
    products: [
        .library(
            name: "DuobaoDownloader",
            targets: ["DuobaoDownloader"]
        )
    ],
    dependencies: [
        .package(path: "../DuobaoCore")
    ],
    targets: [
        .target(
            name: "DuobaoDownloader",
            dependencies: ["DuobaoCore"],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        )
    ]
)
