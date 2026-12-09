import Foundation

/// App-managed recording audio represented by one immutable physical CAF segment.
package struct RecordingAudioSegmentRecord: Codable, Equatable, Sendable {
    package var id: UUID
    package var recordingSessionId: UUID
    package var source: RecordingAudioSource
    package var segmentIndex: Int
    package var generationId: UUID
    package var state: RecordingAudioSegmentState
    package var partialRelativePath: String
    package var finalRelativePath: String
    package var sampleRate: Double
    package var channelCount: Int
    package var sealedFrameCount: Int64?
    package var sessionStartOffsetSeconds: TimeInterval
    package var sessionEndOffsetSeconds: TimeInterval?
    package var byteCount: Int64?
    package var sha256: Data?
    package var finalizationStartedAt: Date?
    package var integrityVerifiedAt: Date?
    package var finalizedAt: Date?
    package var purgeRequestedAt: Date?
    package var purgedAt: Date?
    package var failureStage: String?
    package var failureCode: String?
    package var createdAt: Date
    package var updatedAt: Date

    package init(
        id: UUID,
        recordingSessionId: UUID,
        source: RecordingAudioSource,
        segmentIndex: Int,
        generationId: UUID,
        state: RecordingAudioSegmentState,
        partialRelativePath: String,
        finalRelativePath: String,
        sampleRate: Double,
        channelCount: Int,
        sealedFrameCount: Int64? = nil,
        sessionStartOffsetSeconds: TimeInterval,
        sessionEndOffsetSeconds: TimeInterval? = nil,
        byteCount: Int64? = nil,
        sha256: Data? = nil,
        finalizationStartedAt: Date? = nil,
        integrityVerifiedAt: Date? = nil,
        finalizedAt: Date? = nil,
        purgeRequestedAt: Date? = nil,
        purgedAt: Date? = nil,
        failureStage: String? = nil,
        failureCode: String? = nil,
        createdAt: Date,
        updatedAt: Date
    ) {
        self.id = id
        self.recordingSessionId = recordingSessionId
        self.source = source
        self.segmentIndex = segmentIndex
        self.generationId = generationId
        self.state = state
        self.partialRelativePath = partialRelativePath
        self.finalRelativePath = finalRelativePath
        self.sampleRate = sampleRate
        self.channelCount = channelCount
        self.sealedFrameCount = sealedFrameCount
        self.sessionStartOffsetSeconds = sessionStartOffsetSeconds
        self.sessionEndOffsetSeconds = sessionEndOffsetSeconds
        self.byteCount = byteCount
        self.sha256 = sha256
        self.finalizationStartedAt = finalizationStartedAt
        self.integrityVerifiedAt = integrityVerifiedAt
        self.finalizedAt = finalizedAt
        self.purgeRequestedAt = purgeRequestedAt
        self.purgedAt = purgedAt
        self.failureStage = failureStage
        self.failureCode = failureCode
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}
