// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "DahliaNative",
    platforms: [.macOS(.v26)],
    dependencies: [
        .package(path: "../desktop/Vendor"),
        .package(url: "https://github.com/argmaxinc/argmax-oss-swift.git", exact: "1.0.0"),
        .package(url: "https://github.com/SDWebImage/libwebp-Xcode.git", exact: "1.6.0"),
    ],
    targets: [
        .target(name: "DahliaFoundation"),
        .executableTarget(
            name: "DahliaNative",
            dependencies: [
                "DahliaFoundation", .product(name: "DahliaAEC3", package: "Vendor"),
                .product(name: "WhisperKit", package: "argmax-oss-swift"),
                .product(name: "libwebp", package: "libwebp-Xcode"),
            ],
            linkerSettings: [.linkedLibrary("c++")]
        ),
        .testTarget(name: "DahliaNativeTests", dependencies: ["DahliaNative"]),
    ]
)
