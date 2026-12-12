// swift-tools-version: 6.0
import Foundation
import PackageDescription

let info = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .appendingPathComponent("Loopback-Info.plist").path

let package = Package(
    name: "MixedTableCheck",
    platforms: [.macOS(.v14)],
    dependencies: [.package(path: "../../Modules/TundraRoomKit")],
    targets: [
        .executableTarget(
            name: "Seat",
            dependencies: [.product(name: "TundraRoomKit", package: "TundraRoomKit")],
            linkerSettings: [
                // The command-line checker uses only the literal loopback address, including on macOS 14+.
                .unsafeFlags(["-Xlinker", "-sectcreate", "-Xlinker", "__TEXT", "-Xlinker", "__info_plist",
                              "-Xlinker", info], .when(platforms: [.macOS]))
            ])
    ])
