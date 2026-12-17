// swift-tools-version: 5.9
import PackageDescription
let package = Package(
    name: "RuntimeAppUI",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "RuntimeAppUI", targets: ["RuntimeAppUI"])],
    dependencies: [
        .package(path: "../runtime-storage"),
        .package(path: "../runtime-vm-config"),
        .package(path: "../runtime-vm-lifecycle"),
        .package(path: "../runtime-vm-diagnostics"),
        .package(path: "../runtime-android-images"),
        .package(path: "../runtime-display")
    ],
    targets: [.target(name: "RuntimeAppUI", dependencies: [
        .product(name: "RuntimeDiskStore", package: "runtime-storage"),
        .product(name: "RuntimeVMConfig", package: "runtime-vm-config"),
        .product(name: "RuntimeVMLifecycle", package: "runtime-vm-lifecycle"),
        .product(name: "RuntimeDiagnostics", package: "runtime-vm-diagnostics"),
        .product(name: "AndroidImageLibrary", package: "runtime-android-images"),
        .product(name: "RuntimeDisplay", package: "runtime-display")
    ])]
)
