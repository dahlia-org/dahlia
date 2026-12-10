import DahliaCapture
import DahliaDomain
import DahliaFoundation
import Foundation

package struct ScreenshotCapturePersistenceAdapter: ScreenshotPersistenceSink {
    package let meetingID: UUID
    package let sessionID: UUID?
    package let dbQueue: any WriteDatabase
    package var contentProvider = ScreenshotContentProvider()
    package let onPersisted: @MainActor @Sendable (MeetingScreenshotRecord) -> Void

    package func persist(
        capturedAt: Date,
        encodedData: Data,
        mimeType: String,
        cropRect: ScreenshotCropRect?
    ) async throws -> ScreenshotPersistedHandler {
        let record = AutomaticScreenshotCaptureService.makeRecord(
            capturedAt: capturedAt, meetingID: meetingID, sessionID: sessionID,
            encodedData: encodedData, mimeType: mimeType, cropRect: cropRect
        )
        try await contentProvider.persistCapture(record, dbQueue: dbQueue)
        return { onPersisted(record.metadataOnly()) }
    }
}

package extension AutomaticScreenshotCaptureRequest {
    init(
        source: ScreenshotCaptureSource,
        intervalSeconds: Int,
        usesAdaptiveInterval: Bool,
        changeThresholdRatio: Double,
        detectsChangesInSharedContentOnly: Bool,
        cropsToSharedContent: Bool,
        meetingID: UUID,
        sessionID: UUID?,
        dbQueue: any WriteDatabase,
        contentProvider: ScreenshotContentProvider = ScreenshotContentProvider(),
        onPersisted: @escaping @MainActor @Sendable (MeetingScreenshotRecord) -> Void,
        onFailure: @escaping @MainActor @Sendable (Error) -> Void
    ) {
        self.init(
            source: source, intervalSeconds: intervalSeconds, usesAdaptiveInterval: usesAdaptiveInterval,
            changeThresholdRatio: changeThresholdRatio,
            detectsChangesInSharedContentOnly: detectsChangesInSharedContentOnly, cropsToSharedContent: cropsToSharedContent,
            persistence: ScreenshotCapturePersistenceAdapter(
                meetingID: meetingID, sessionID: sessionID, dbQueue: dbQueue, contentProvider: contentProvider, onPersisted: onPersisted
            ), onFailure: onFailure
        )
    }
}

package extension AutomaticScreenshotCaptureService {
    static func makeRecord(
        capturedAt: Date,
        meetingID: UUID,
        sessionID: UUID?,
        encodedData: Data,
        mimeType: String,
        cropRect: ScreenshotCropRect? = nil
    ) -> MeetingScreenshotRecord {
        let size = ImageEncoder.pixelSize(of: encodedData)
        return MeetingScreenshotRecord(
            id: UUID.v7(),
            meetingId: meetingID,
            sessionId: sessionID,
            capturedAt: capturedAt,
            imageData: encodedData,
            mimeType: mimeType,
            contentHash: ScreenshotRemoteReference.digest(encodedData),
            contentLength: encodedData.count,
            pixelWidth: size?.width,
            pixelHeight: size?.height,
            cropRect: cropRect?.validated
        )
    }

}

package extension FeatureErrorReporter {
    static func reportScreenshotDiagnostic(_ diagnostic: ScreenshotCaptureDiagnostic) {
        switch diagnostic {
        case let .slowStage(stage, milliseconds):
            let stage: ApplicationDiagnostics.ScreenshotEvent.Stage = switch stage {
            case .fingerprint: .fingerprint
            case .encoding: .encoding
            case .persistence: .persistence
            }
            ApplicationDiagnostics.reportScreenshot(.slowStage(stage, milliseconds))
        case .streamRestart: ApplicationDiagnostics.reportScreenshot(.streamRestart)
        }
    }
}
