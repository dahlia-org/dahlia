import Foundation

package typealias ScreenshotPersistedHandler = @MainActor @Sendable () -> Void

package protocol ScreenshotPersistenceSink: Sendable {
    func persist(capturedAt: Date, encodedData: Data, mimeType: String) async throws -> ScreenshotPersistedHandler
}

package enum ScreenshotCaptureDiagnostic: Sendable {
    package enum Stage: String, Sendable { case fingerprint, encoding, persistence }
    case slowStage(Stage, durationMilliseconds: Int)
    case streamRestart
}
