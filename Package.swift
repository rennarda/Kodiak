// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "Kodiak",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "Kodiak", targets: ["Kodiak"]),
        .executable(name: "kodiak", targets: ["KodiakCLI"]),
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-argument-parser.git", from: "1.3.0"),
        .package(url: "https://github.com/apple/swift-markdown.git", from: "0.4.0"),
        .package(url: "https://github.com/LebJe/TOMLKit.git", from: "0.6.0"),
    ],
    targets: [
        .target(
            name: "Kodiak",
            dependencies: [
                .product(name: "Markdown", package: "swift-markdown"),
                .product(name: "TOMLKit", package: "TOMLKit"),
            ]
        ),
        .executableTarget(
            name: "KodiakCLI",
            dependencies: [
                "Kodiak",
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
            ],
            path: "Sources/KodiakCLI"
        ),
        .testTarget(
            name: "KodiakTests",
            dependencies: ["Kodiak"],
            resources: [.copy("Fixtures")]
        ),
        .testTarget(
            name: "KodiakIntegrationTests",
            dependencies: ["Kodiak"]
        ),
    ]
)
