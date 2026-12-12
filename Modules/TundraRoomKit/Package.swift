// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "TundraRoomKit",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "TundraRoomKit", targets: ["TundraRoomKit"])],
    targets: [
        .target(name: "TundraRoomKit"), .testTarget(name: "TundraRoomKitTests", dependencies: ["TundraRoomKit"]),
    ]
)
