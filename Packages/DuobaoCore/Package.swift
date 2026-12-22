// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "DuobaoCore",
    platforms: [
        .macOS("27.0")
    ],
    products: [
        .library(
            name: "DuobaoCore",
            targets: ["DuobaoCore"]
        )
    ],
    targets: [
        .target(
            name: "DuobaoCore",
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .testTarget(
            name: "DuobaoCoreTests",
            dependencies: ["DuobaoCore"],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        )
    ]
)
