// swift-tools-version: 6.2
import PackageDescription

let documents = [
    "canvas-icons.json", "canvas-surface.global.js", "canvas-surface.html", "viewer.css",
    "CascadiaMono-400.woff2", "CascadiaMono-700.woff2", "NotoSansJP-400.woff2", "NotoSansJP-700.woff2",
    "chat-surface.global.js", "chat-surface.html", "transcript-surface.global.js", "transcript-surface.html",
    "document-core.global.js", "document-editor.css", "document-editor.global.js", "document-editor.html",
    "DOCUMENT-LICENSES.txt", "FONT-LICENSES.txt",
].map { Resource.copy("../../../../packages/ui/Resources/Documents/\($0)") }

let agentMascots = ([
    "A1", "B1", "D1", "E1", "F1", "G1", "H1", "H2", "I1", "J1", "K2", "L2", "M1", "N1", "O1", "P3", "Q1", "R3", "S2", "T1",
].map { "AgentMascot\($0).webp" } + ["AgentMascots-LICENSE.txt"]).map {
    Resource.copy("../../../../packages/ui/Resources/AgentMascots/\($0)")
}

let package = Package(
    name: "Dahlia",
    defaultLocalization: "ja",
    platforms: [
        .macOS(.v26),
    ],
    products: [
        .executable(name: "Dahlia", targets: ["Dahlia"]),
        .executable(name: "dahlia-mcp", targets: ["DahliaMCP"]),
        .executable(name: "dahlia-search-ranking-benchmark", targets: ["DahliaSearchRankingBenchmark"]),
    ],
    dependencies: [
        .package(url: "https://github.com/groue/GRDB.swift.git", from: "7.0.0"),
        .package(url: "https://github.com/getsentry/sentry-cocoa", from: "9.10.0"),
        .package(url: "https://github.com/TelemetryDeck/SwiftSDK", from: "2.13.0"),
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.9.2"),
        .package(url: "https://github.com/argmaxinc/argmax-oss-swift.git", exact: "1.0.0"),
        .package(url: "https://github.com/SDWebImage/libwebp-Xcode.git", exact: "1.6.0"),
    ],
    targets: [
        .binaryTarget(
            name: "DahliaAEC3",
            path: "Vendor/DahliaAEC3.xcframework"
        ),
        .binaryTarget(
            name: "DahliaLindera",
            path: "Vendor/DahliaLindera.xcframework"
        ),
        .target(
            name: "DahliaFoundation",
            dependencies: [.product(name: "libwebp", package: "libwebp-Xcode")],
            path: "apps/macos/Sources/DahliaFoundation",
            resources: [
                .process("Resources"), .copy("Skills"), .copy("AgentDefinitions"),
                .copy("../../../../packages/ui/Resources/Canvas/canvas-check.global.js"),
                .copy("../../../../packages/ui/Resources/Canvas/CanvasIcons.json"),
            ]
        ),
        .target(
            name: "DahliaStorage",
            dependencies: [
                "DahliaFoundation",
                "DahliaLindera",
                .product(name: "GRDB", package: "GRDB.swift"),
                .product(name: "GRDBSQLite", package: "GRDB.swift"),
            ],
            path: "apps/macos/Sources/DahliaStorage",
            exclude: ["AGENTS.md", "CLAUDE.md"]
        ),
        .target(
            name: "DahliaDomain",
            dependencies: [
                "DahliaFoundation", "DahliaStorage",
                .product(name: "GRDB", package: "GRDB.swift"),
                .product(name: "GRDBSQLite", package: "GRDB.swift"),
            ],
            path: "apps/macos/Sources/DahliaDomain"
        ),
        .target(
            name: "DahliaCapture",
            dependencies: ["DahliaFoundation", "DahliaAEC3", .product(name: "WhisperKit", package: "argmax-oss-swift")],
            path: "apps/macos/Sources/DahliaCapture"
        ),
        .target(
            name: "DahliaRecordingWorkflow",
            dependencies: ["DahliaCapture", "DahliaDomain", "DahliaFoundation", "DahliaStorage", .product(name: "GRDB", package: "GRDB.swift")],
            path: "apps/macos/Sources/DahliaRecordingWorkflow"
        ),
        .target(
            name: "DahliaProviderAccounts",
            dependencies: ["DahliaDomain", "DahliaFoundation", "DahliaStorage", .product(name: "GRDB", package: "GRDB.swift")],
            path: "apps/macos/Sources/DahliaProviderAccounts"
        ),
        .target(
            name: "DahliaAI",
            dependencies: [
                "DahliaDomain",
                "DahliaProviderAccounts",
                "DahliaFoundation",
                "DahliaStorage",
                .product(name: "GRDB", package: "GRDB.swift"),
            ],
            path: "apps/macos/Sources/DahliaAI"
        ),
        .target(
            name: "DahliaCalendar",
            dependencies: [
                "DahliaDomain",
                "DahliaFoundation",
                "DahliaProviderAccounts",
                "DahliaStorage",
                .product(name: "GRDB", package: "GRDB.swift"),
            ],
            path: "apps/macos/Sources/DahliaCalendar"
        ),
        .target(
            name: "DahliaWebSupport",
            path: "apps/macos/Sources/DahliaWebSupport"
        ),
        .target(
            name: "DahliaMCPServerLib",
            dependencies: ["DahliaFoundation", "DahliaDomain", "DahliaWebSupport"],
            path: "apps/macos/Sources/DahliaMCPServerLib"
        ),
        .executableTarget(
            name: "DahliaMCP",
            dependencies: [
                "DahliaDomain",
                "DahliaFoundation",
                "DahliaMCPServerLib",
                .product(name: "TelemetryDeck", package: "SwiftSDK"),
            ],
            path: "apps/macos/Sources/DahliaMCP"
        ),
        .executableTarget(
            name: "DahliaSearchRankingBenchmark",
            dependencies: [
                "DahliaDomain",
                "DahliaStorage",
                .product(name: "GRDB", package: "GRDB.swift"),
            ],
            path: "Tools/SearchRankingBenchmark"
        ),
        .target(
            name: "DahliaUI",
            dependencies: [
                "DahliaFoundation",
                "DahliaDomain",
                "DahliaAI",
                "DahliaCapture",
                "DahliaRecordingWorkflow",
                "DahliaProviderAccounts",
                "DahliaCalendar",
                "DahliaWebSupport",
            ],
            path: "apps/macos/Sources/DahliaUI",
            exclude: ["AGENTS.md", "CLAUDE.md"]
        ),
        .executableTarget(
            name: "Dahlia",
            dependencies: [
                "DahliaUI",
                "DahliaCapture",
                "DahliaRecordingWorkflow",
                "DahliaProviderAccounts",
                "DahliaCalendar",
                "DahliaAI",
                "DahliaDomain",
                "DahliaMCPServerLib",
                "DahliaFoundation",
                .product(name: "Sentry", package: "sentry-cocoa"),
                .product(name: "TelemetryDeck", package: "SwiftSDK"),
                .product(name: "Sparkle", package: "Sparkle"),
            ],
            path: "apps/macos/Sources/Dahlia",
            exclude: [
                "AGENTS.md",
                "CLAUDE.md",
                "pi-shared",
            ],
            resources: [
                .process("Resources"), .copy("AgentSkills"), .copy("PiExtension"), .copy("../../../../packages/pi-shared"),
            ] + documents + agentMascots,
            linkerSettings: [
                .linkedLibrary("c++"),
                .linkedFramework("CoreFoundation"),
                .unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"]),
            ]
        ),
        .testTarget(
            name: "DahliaFoundationTests",
            dependencies: ["DahliaFoundation"],
            path: "apps/macos/Tests/DahliaFoundationTests"
        ),
        .testTarget(
            name: "DahliaStorageTests",
            dependencies: ["DahliaFoundation", "DahliaStorage", .product(name: "GRDB", package: "GRDB.swift")],
            path: "apps/macos/Tests/DahliaStorageTests"
        ),
        .testTarget(
            name: "DahliaDomainTests",
            dependencies: ["DahliaDomain", "DahliaFoundation", "DahliaStorage", .product(name: "GRDB", package: "GRDB.swift")],
            path: "apps/macos/Tests/DahliaDomainTests"
        ),
        .testTarget(
            name: "DahliaProviderAccountsTests",
            dependencies: ["DahliaDomain", "DahliaFoundation", "DahliaProviderAccounts", "DahliaStorage", .product(name: "GRDB", package: "GRDB.swift")],
            path: "apps/macos/Tests/DahliaProviderAccountsTests"
        ),
        .testTarget(
            name: "DahliaRecordingWorkflowTests",
            dependencies: ["DahliaCapture", "DahliaDomain", "DahliaFoundation", "DahliaRecordingWorkflow", "DahliaStorage", "DahliaAEC3", .product(name: "GRDB", package: "GRDB.swift")],
            path: "apps/macos/Tests/DahliaRecordingWorkflowTests"
        ),
        .testTarget(
            name: "DahliaCalendarTests",
            dependencies: ["DahliaCalendar", "DahliaDomain", "DahliaFoundation", "DahliaProviderAccounts"],
            path: "apps/macos/Tests/DahliaCalendarTests"
        ),
        .testTarget(
            name: "DahliaMCPServerTests",
            dependencies: ["DahliaDomain", "DahliaFoundation", "DahliaMCPServerLib", "DahliaStorage", .product(name: "GRDB", package: "GRDB.swift")],
            path: "apps/macos/Tests/DahliaMCPServerTests"
        ),
        .testTarget(
            name: "DahliaUITests",
            dependencies: ["DahliaAI", "DahliaCalendar", "DahliaCapture", "DahliaDomain", "DahliaFoundation", "DahliaMCPServerLib", "DahliaProviderAccounts", "DahliaRecordingWorkflow", "DahliaStorage", "DahliaUI", "DahliaAEC3", .product(name: "GRDB", package: "GRDB.swift")],
            path: "apps/macos/Tests/DahliaUITests"
        ),
        .testTarget(
            name: "DahliaAITests",
            dependencies: ["DahliaAI", "DahliaDomain", "DahliaFoundation", "DahliaStorage", .product(name: "GRDB", package: "GRDB.swift")],
            path: "apps/macos/Tests/DahliaAITests"
        ),
        .testTarget(
            name: "DahliaCaptureTests",
            dependencies: ["DahliaCapture", "DahliaFoundation", "DahliaAEC3"],
            path: "apps/macos/Tests/DahliaCaptureTests"
        ),
        .testTarget(
            name: "DahliaTests",
            dependencies: [
                "Dahlia",
                "DahliaUI",
                "DahliaCapture",
                "DahliaRecordingWorkflow",
                "DahliaProviderAccounts",
                "DahliaCalendar",
                "DahliaAI",
                "DahliaDomain",
                "DahliaStorage",
                "DahliaMCPServerLib",
                "DahliaFoundation",
                "DahliaSearchRankingBenchmark",
            ],
            path: "apps/macos/Tests/DahliaTests",
            resources: [.copy("Fixtures")]
        ),
    ]
)
