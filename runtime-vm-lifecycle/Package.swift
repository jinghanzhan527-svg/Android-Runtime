// swift-tools-version: 5.9
import PackageDescription
let package = Package(
    name: "RuntimeVMLifecycle",
    platforms: [.iOS(.v17), .macOS(.v13)],
    products: [.library(name: "RuntimeVMLifecycle", targets: ["RuntimeVMLifecycle"])],
    dependencies: [.package(path: "../runtime-vm-config")],
    targets: [
        .target(name: "CRuntimeVMLifecycle"),
        .target(name: "RuntimeVMLifecycle", dependencies: [
            "CRuntimeVMLifecycle",
            .product(name: "RuntimeVMConfig", package: "runtime-vm-config")
        ])
    ]
)
