// swift-tools-version: 5.9
import PackageDescription
let package = Package(
    name: "AndroidImageLibrary",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "AndroidImageLibrary", targets: ["AndroidImageLibrary"])],
    targets: [
        .target(name: "CAndroidImage"),
        .target(name: "AndroidImageLibrary", dependencies: ["CAndroidImage"])
    ]
)
