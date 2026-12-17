// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "RaceCullCore",
    platforms: [
        .iOS(.v17)
    ],
    products: [
        .library(name: "RaceCullCore", targets: ["RaceCullCore"])
    ],
    targets: [
        .target(name: "RaceCullCore"),
        .testTarget(name: "RaceCullCoreTests", dependencies: ["RaceCullCore"])
    ]
)
