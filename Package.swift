// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "MacCleanX",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "MacCleanX", targets: ["MacCleanX"])],
    targets: [
        .executableTarget(name: "MacCleanX", path: "src")
    ]
)
