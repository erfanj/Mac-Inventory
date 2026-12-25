// swift-tools-version: 6.1
import PackageDescription

let package = Package(
    name: "InventoryCore",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "InventoryCore", targets: ["InventoryCore"]),
        .executable(name: "inventory", targets: ["InventoryCLI"]),
    ],
    targets: [
        .target(name: "InventoryCore"),
        .executableTarget(name: "InventoryCLI", dependencies: ["InventoryCore"]),
        .testTarget(name: "InventoryCoreTests", dependencies: ["InventoryCore"]),
    ],
    swiftLanguageModes: [.v6]
)
