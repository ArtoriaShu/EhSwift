// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ComicCore",
    platforms: [
        .iOS(.v18),
        .macOS(.v15)
    ],
    products: [
        .library(
            name: "ComicCore",
            targets: ["ComicCore"]
        )
    ],
    targets: [
        .target(
            name: "ComicCore",
            resources: [
                .copy("Resources/MockCatalogFixture.json")
            ]
        ),
        .testTarget(
            name: "ComicCoreTests",
            dependencies: ["ComicCore"]
        )
    ]
)
