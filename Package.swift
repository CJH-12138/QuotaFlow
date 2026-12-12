// swift-tools-version: 6.2
import PackageDescription
let package = Package(
    name: "QuotaFlow",
    platforms: [.macOS(.v26)],
    targets: [
        .target(name: "FlowCore"),
        .executableTarget(name: "QuotaFlow", dependencies: ["FlowCore"]),
        .testTarget(name: "FlowCoreTests", dependencies: ["FlowCore"])
    ],
    swiftLanguageModes: [.v5]
)
