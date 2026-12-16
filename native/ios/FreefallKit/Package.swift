// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "FreefallKit",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "FreefallKit", targets: ["FreefallKit"]),
        .executable(name: "freefall-bench", targets: ["freefall-bench"]),
    ],
    targets: [
        .target(name: "FreefallKit"),
        .executableTarget(name: "freefall-bench", dependencies: ["FreefallKit"]),
        .testTarget(name: "FreefallKitTests", dependencies: ["FreefallKit"]),
    ]
)
