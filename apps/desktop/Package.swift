// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "MeetingAudio",
    platforms: [.macOS(.v26)],
    targets: [
        .executableTarget(name: "MeetingAudio"),
        .testTarget(name: "MeetingAudioTests", dependencies: ["MeetingAudio"]),
    ]
)
