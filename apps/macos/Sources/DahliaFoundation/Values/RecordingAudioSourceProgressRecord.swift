import Foundation

/// Durable progress for one source. Required sources define the session-wide minimum cursor.
package struct RecordingAudioSourceProgressRecord: Codable, Equatable, Sendable {
    package var recordingSessionId: UUID
    package var source: RecordingAudioSource
    package var isRequired: Bool
    package var captureState: RecordingAudioSourceCaptureState
    package var durableThroughOffsetSeconds: TimeInterval
    package var lastContiguousReadySegmentIndex: Int?
    package var failureCode: String?
    package var createdAt: Date
    package var updatedAt: Date

    package init(
        recordingSessionId: UUID,
        source: RecordingAudioSource,
        isRequired: Bool,
        captureState: RecordingAudioSourceCaptureState,
        durableThroughOffsetSeconds: TimeInterval,
        lastContiguousReadySegmentIndex: Int? = nil,
        failureCode: String? = nil,
        createdAt: Date,
        updatedAt: Date
    ) {
        self.recordingSessionId = recordingSessionId
        self.source = source
        self.isRequired = isRequired
        self.captureState = captureState
        self.durableThroughOffsetSeconds = durableThroughOffsetSeconds
        self.lastContiguousReadySegmentIndex = lastContiguousReadySegmentIndex
        self.failureCode = failureCode
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}
