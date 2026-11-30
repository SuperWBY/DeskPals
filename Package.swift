// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "DeskPals",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "DeskPalsCore", targets: ["DeskPalsCore"]),
        .executable(name: "DeskPals", targets: ["DeskPals"])
    ],
    targets: [
        .target(
            name: "DeskPalsCore",
            dependencies: [],
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .executableTarget(
            name: "DeskPals",
            dependencies: ["DeskPalsCore"],
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .executableTarget(
            name: "DeskPalsSelfTest",
            dependencies: ["DeskPalsCore"],
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .testTarget(
            name: "DeskPalsCoreTests",
            dependencies: ["DeskPalsCore"],
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        )
    ]
)
