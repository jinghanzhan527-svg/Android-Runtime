// swift-tools-version: 5.9
import PackageDescription
let package = Package(
    name: "AndroidImageLibrary",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "AndroidImageLibrary", targets: ["AndroidImageLibrary"])],
    dependencies: [
        .package(path: "../runtime-storage"),
        .package(path: "../runtime-vm-config")
    ],
    targets: [
        .target(name: "CAndroidImage", linkerSettings: [.linkedLibrary("z")]),
        .target(name: "AndroidImageLibrary", dependencies: [
            "CAndroidImage",
            .product(name: "RuntimeDiskStore", package: "runtime-storage"),
            .product(name: "RuntimeVMConfig", package: "runtime-vm-config")
        ])
    ]
)
