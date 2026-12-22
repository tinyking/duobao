// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "DuobaoPublisher",
    platforms: [
        .macOS("27.0")
    ],
    products: [
        .library(
            name: "DuobaoPublisher",
            targets: ["DuobaoPublisher"]
        )
    ],
    dependencies: [
        .package(path: "../DuobaoCore")
    ],
    targets: [
        .target(
            name: "DuobaoPublisher",
            dependencies: ["DuobaoCore"],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        )
    ]
)
