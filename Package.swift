// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "lr2photos",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "LR2Core", linkerSettings: [.linkedLibrary("sqlite3")]),
        .target(name: "PhotosBridge", linkerSettings: [.linkedFramework("Photos")]),
        .executableTarget(name: "lr2photos", dependencies: ["LR2Core", "PhotosBridge"]),
        .testTarget(name: "LR2CoreTests", dependencies: ["LR2Core"]),
    ],
    swiftLanguageModes: [.v5]
)
