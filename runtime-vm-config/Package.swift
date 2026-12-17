// swift-tools-version: 5.9
import PackageDescription
let package = Package(
    name: "RuntimeVMConfig",
    platforms: [.iOS(.v17), .macOS(.v13)],
    products: [.library(name: "RuntimeVMConfig", targets: ["RuntimeVMConfig"])],
    dependencies: [.package(path: "../runtime-storage")],
    targets: [
        .target(name: "CRuntimeVMConfig"),
        .target(name: "RuntimeVMConfig", dependencies: [
            "CRuntimeVMConfig",
            .product(name: "RuntimeDiskStore", package: "runtime-storage")
        ]),
        .testTarget(name: "RuntimeVMConfigTests", dependencies: [
            "RuntimeVMConfig",
            .product(name: "RuntimeDiskStore", package: "runtime-storage")
        ])
    ]
)
