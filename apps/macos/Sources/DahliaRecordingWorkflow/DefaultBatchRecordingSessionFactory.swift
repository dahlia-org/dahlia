import DahliaCapture
import DahliaDomain
import DahliaFoundation
import Foundation

/// CAF batch recorderを生成するdefault factory。
package struct DefaultBatchRecordingSessionFactory: BatchRecordingSessionFactory {
    package let metadata: RecordingAudioMetadataStore
    package var managedRootURL: URL = BatchAudioStorage.managedRootURL
    package let meetingId: UUID

    package func makeSession(
        recordingSessionId: UUID,
        recordingStartTime: Date,
        sampleRate: Double
    ) throws -> any BatchRecordingSession {
        try DefaultBatchRecordingSession(session: BatchAudioRecordingSession(
            metadata: metadata,
            managedRootURL: managedRootURL,
            meetingId: meetingId,
            recordingSessionId: recordingSessionId,
            recordingStartTime: recordingStartTime,
            sampleRate: sampleRate
        ))
    }

    package init(metadata: RecordingAudioMetadataStore, managedRootURL: URL = BatchAudioStorage.managedRootURL, meetingId: UUID) {
        self.metadata = metadata
        self.managedRootURL = managedRootURL
        self.meetingId = meetingId
    }
}
