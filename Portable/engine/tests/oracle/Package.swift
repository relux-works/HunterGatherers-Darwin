// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ClassicComparison",
    dependencies: [
        .package(path: "../../../../Modules/HunterGatherersCore"),
        .package(url: "https://github.com/relux-works/swift-relux.git", from: "9.2.0")
    ],
    targets: [
        .executableTarget(name: "Compare", dependencies: [
            .product(name: "HunterGatherersCore", package: "HunterGatherersCore"),
            .product(name: "HunterGatherersGameLoop", package: "HunterGatherersCore"),
            .product(name: "Relux", package: "swift-relux")
        ])
    ]
)
