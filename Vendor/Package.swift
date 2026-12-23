// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "DahliaVendor",
    products: [
        .library(name: "DahliaAEC3", targets: ["DahliaAEC3"]),
        .library(name: "DahliaLindera", targets: ["DahliaLindera"]),
    ],
    targets: [
        .binaryTarget(name: "DahliaAEC3", path: "DahliaAEC3.xcframework"),
        .binaryTarget(name: "DahliaLindera", path: "DahliaLindera.xcframework"),
    ]
)
