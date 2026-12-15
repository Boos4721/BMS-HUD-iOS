// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "BMSCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "BMSCore", targets: ["BMSCore"])],
    targets: [
        .target(name: "BMSCore"),
        .testTarget(name: "BMSCoreTests", dependencies: ["BMSCore"])
    ]
)
