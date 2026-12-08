// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Cxone",
    defaultLocalization: "en",
    platforms: [.iOS(.v15), .macOS(.v12)], // macOS only so `swift test` runs the pure bridge logic
    products: [
        .library(name: "Cxone", targets: ["Cxone"]),
    ],
    targets: [
        .target(name: "Cxone", resources: [.process("Resources")]),
        .testTarget(name: "CxoneTests", dependencies: ["Cxone"]),
    ]
)
