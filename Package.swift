// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "SnipSnapSend",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "SnipSnapSend", targets: ["SnipSnapSend"])
    ],
    targets: [
        .executableTarget(name: "SnipSnapSend"),
        .testTarget(name: "SnipSnapSendTests", dependencies: ["SnipSnapSend"])
    ],
    swiftLanguageVersions: [.v5]
)
