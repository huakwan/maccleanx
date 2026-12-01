// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "MacZestKit",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "MacZestKit", targets: ["MacZestKit"])],
    targets: [
        .executableTarget(name: "MacZestKit", path: "src")
    ]
)
