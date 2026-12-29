// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "DevDock",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "DevDock", resources: [.process("../../Resources")]),
        .testTarget(name: "DevDockTests", dependencies: ["DevDock"])
    ]
)
