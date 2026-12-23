// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "DahliaUpdates",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "DahliaUpdates", type: .dynamic, targets: ["DahliaUpdates"]),
    ],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.9.4"),
    ],
    targets: [
        .target(name: "DahliaUpdates", dependencies: [.product(name: "Sparkle", package: "Sparkle")]),
    ]
)
