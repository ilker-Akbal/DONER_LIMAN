// swift-tools-version: 5.9
// Xcode-only local StoreKit checks. The distribution project copies only DLStore.swift and DLBridge.m.
import PackageDescription

let package = Package(
    name: "DLCatalog",
    platforms: [.macOS(.v14)],
    products: [.library(name: "DLCatalog", targets: ["DLCatalog"])],
    targets: [
        .target(name: "DLCatalog", path: ".", exclude: ["PriceTests", "DLBridge.m", "DLProducts.storekit"], sources: ["DLStore.swift"]),
        .testTarget(name: "PriceTests", dependencies: ["DLCatalog"], path: "PriceTests")
    ]
)
