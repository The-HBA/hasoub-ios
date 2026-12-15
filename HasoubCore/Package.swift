// swift-tools-version:5.9
// HasoubCore: the iOS app's pure logic (pairing, phone key, queue, ingest request), Foundation only,
// so its tests run on Linux in the official swift Docker image as well as on macOS.
import PackageDescription

let package = Package(
    name: "HasoubCore",
    platforms: [.iOS(.v17), .macOS(.v13)],
    products: [
        .library(name: "HasoubCore", targets: ["HasoubCore"]),
    ],
    targets: [
        .target(name: "HasoubCore"),
        .testTarget(name: "HasoubCoreTests", dependencies: ["HasoubCore"]),
    ]
)
