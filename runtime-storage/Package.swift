// swift-tools-version: 5.9
import PackageDescription
let package = Package(
    name: "RuntimeDiskStore",
    platforms: [.iOS(.v17), .macOS(.v13)],
    products: [.library(name: "RuntimeDiskStore", targets: ["RuntimeDiskStore"])],
    targets: [
        .target(name: "CRuntimeDisk"),
        .target(name: "RuntimeDiskStore", dependencies: ["CRuntimeDisk"])
    ]
)
