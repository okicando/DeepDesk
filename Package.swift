// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "DeepDesk",
    defaultLocalization: "zh-Hans",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "DeepDeskCore", targets: ["DeepDeskCore"]),
        .library(name: "DeepDeskUI", targets: ["DeepDeskUI"])
    ],
    targets: [
        .target(name: "DeepDeskCore"),
        .target(name: "DeepDeskUI", dependencies: ["DeepDeskCore"]),
        .testTarget(name: "DeepDeskCoreTests", dependencies: ["DeepDeskCore"]),
        .testTarget(name: "DeepDeskViewTests", dependencies: ["DeepDeskUI", "DeepDeskCore"])
    ]
)
