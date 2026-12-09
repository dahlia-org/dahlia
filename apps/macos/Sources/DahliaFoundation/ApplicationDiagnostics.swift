import Foundation
import os

/// Lossy diagnostic callbacks installed by the executable; feature modules never import an SDK.
package enum ApplicationDiagnostics {
    /// Local Instruments intervals only; never forwarded to diagnostic or telemetry sinks.
    package static let performance = OSSignposter(subsystem: "com.dahlia", category: "Performance")

    package enum Surface: String, Sendable {
        case sidebar, screenshots, transcript, liveSubtitle, chat, other
    }

    package enum ResponsivenessEvent: Sendable {
        case mark(Surface), recording(Bool), webStall(Surface)
        case latency(Surface, SuspendingClock.Instant)
    }

    package enum ScreenshotEvent: Sendable {
        package enum Stage: String, Sendable { case fingerprint, encoding, persistence }
        case slowStage(Stage, Int), streamRestart
    }

    private static let screenshotEvents = OSAllocatedUnfairLock<(@Sendable (ScreenshotEvent) -> Void)?>(initialState: nil)
    package static func setScreenshotEventSink(_ sink: @escaping @Sendable (ScreenshotEvent) -> Void) { screenshotEvents.withLock { $0 = sink } }
    package static func reportScreenshot(_ event: ScreenshotEvent) { screenshotEvents.withLock { $0 }?(event) }

    private static let errors = OSAllocatedUnfairLock<(@Sendable (any Error, [String: String]) -> Void)?>(initialState: nil)
    private static let responsiveness = OSAllocatedUnfairLock<(@Sendable (ResponsivenessEvent) -> Void)?>(initialState: nil)
    private static let screenshots = OSAllocatedUnfairLock<(@Sendable (Int, Int) -> Void)?>(initialState: nil)
    @MainActor private static var usage: (@MainActor @Sendable (UsageTelemetryEvent) -> Void)?
    private static let signposter = OSSignposter(subsystem: "com.dahlia", category: "Responsiveness")

    package static func setErrorSink(_ sink: @escaping @Sendable (any Error, [String: String]) -> Void) {
        errors.withLock { $0 = sink }
    }

    package static func setResponsivenessSink(_ sink: @escaping @Sendable (ResponsivenessEvent) -> Void) {
        responsiveness.withLock { $0 = sink }
    }

    package static func setScreenshotSink(_ sink: @escaping @Sendable (Int, Int) -> Void) {
        screenshots.withLock { $0 = sink }
    }

    @MainActor package static func setUsageSink(_ sink: @escaping @MainActor @Sendable (UsageTelemetryEvent) -> Void) { usage = sink }

    package static func capture(_ error: any Error, context: [String: String]) {
        if let sink = errors.withLock({ $0 }) {
            sink(error, context)
        } else {
            AppLogger(category: "ErrorReporting").error(AppLogger.fields(context) + " " + AppLogger.fields(error))
        }
    }

    @MainActor package static func record(_ event: UsageTelemetryEvent) { usage?(event) }
    package static func mark(_ surface: Surface) { responsiveness.withLock { $0 }?(.mark(surface)) }
    package static func setRecording(_ recording: Bool) { responsiveness.withLock { $0 }?(.recording(recording)) }
    package static func reportWebStall(_ surface: Surface) { responsiveness.withLock { $0 }?(.webStall(surface)) }
    package static func recordLatency(_ surface: Surface, since start: SuspendingClock.Instant) {
        responsiveness.withLock { $0 }?(.latency(surface, start))
    }

    @MainActor package static func measure<T>(_ surface: Surface, _ body: () throws -> T) rethrows -> T {
        let interval = signposter.beginInterval("ApplyUpdate", "\(surface.rawValue, privacy: .public)")
        defer { signposter.endInterval("ApplyUpdate", interval) }
        return try body()
    }

    package static func recordScreenshotCollectionState(countBucket: Int, minimumWidthBucket: Int) {
        screenshots.withLock { $0 }?(countBucket, minimumWidthBucket)
    }
}
