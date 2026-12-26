// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "DahliaSearch",
    platforms: [.macOS(.v26)],
    dependencies: [.package(path: "../desktop/Vendor")],
    targets: [
        .executableTarget(name: "DahliaSearch", dependencies: [.product(name: "DahliaLindera", package: "Vendor")]),
        .testTarget(name: "DahliaSearchTests", dependencies: ["DahliaSearch"]),
    ]
)
