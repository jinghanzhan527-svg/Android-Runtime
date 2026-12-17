// swift-tools-version: 5.9
import PackageDescription
let package = Package(
    name: "RuntimeDisplay",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "RuntimeDisplay", targets: ["RuntimeDisplay"])],
    targets: [
        .target(name: "CRuntimeDisplay"),
        .target(name: "RuntimeDisplay", dependencies: ["CRuntimeDisplay"])
    ]
)
