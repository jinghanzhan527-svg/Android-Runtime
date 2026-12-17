// swift-tools-version: 5.9
import PackageDescription
let package = Package(
    name: "RuntimeDiagnostics",
    platforms: [.iOS(.v17), .macOS(.v13)],
    products: [.library(name: "RuntimeDiagnostics", targets: ["RuntimeDiagnostics"])],
    dependencies: [
        .package(path: "../runtime-vm-config"),
        .package(path: "../runtime-vm-lifecycle")
    ],
    targets: [
        .target(name: "CRuntimeDiagnostics"),
        .target(name: "RuntimeDiagnostics", dependencies: [
            "CRuntimeDiagnostics",
            .product(name: "RuntimeVMConfig", package: "runtime-vm-config"),
            .product(name: "RuntimeVMLifecycle", package: "runtime-vm-lifecycle")
        ])
    ]
)
