import Foundation

/// ひとつづきの録音セッションを表す 値。
package struct RecordingSessionRecord: Codable, Equatable, Sendable {
    package var id: UUID
    package var meetingId: UUID
    package var startedAt: Date
    package var endedAt: Date?
    package var duration: TimeInterval?
    package var offsetSeconds: TimeInterval
    package var createdAt: Date
    package var updatedAt: Date
    package var transcriptionMode: TranscriptionMode = .realtime
    package var batchCompletedAt: Date?
    package var batchLastError: String?
    package var batchLastAttemptAt: Date?
    package var batchAttemptCount = 0
    package var batchDiscardedAt: Date?
    package var batchFailureKind: BatchFailureKind?
    package var batchLanguageDetectionMode: BatchLanguageDetectionMode = .manual
    package var batchSelectedLocaleIdentifier: String?
    package var batchAutomaticLanguageCandidatesJSON: String?
    package var processingJSON: String?

    /// A completed transcript is being rebuilt while the previous successful result remains available.
    package var isBatchRetranscriptionPending: Bool {
        guard let batchCompletedAt, let batchLastAttemptAt else { return false }
        return batchLastAttemptAt > batchCompletedAt
    }

    package init(
        id: UUID,
        meetingId: UUID,
        startedAt: Date,
        endedAt: Date? = nil,
        duration: TimeInterval? = nil,
        offsetSeconds: TimeInterval,
        createdAt: Date,
        updatedAt: Date,
        transcriptionMode: TranscriptionMode = .realtime,
        batchCompletedAt: Date? = nil,
        batchLastError: String? = nil,
        batchLastAttemptAt: Date? = nil,
        batchAttemptCount: Int = 0,
        batchDiscardedAt: Date? = nil,
        batchFailureKind: BatchFailureKind? = nil,
        batchLanguageDetectionMode: BatchLanguageDetectionMode = .manual,
        batchSelectedLocaleIdentifier: String? = nil,
        batchAutomaticLanguageCandidatesJSON: String? = nil,
        processingJSON: String? = nil
    ) {
        self.id = id
        self.meetingId = meetingId
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.duration = duration
        self.offsetSeconds = offsetSeconds
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.transcriptionMode = transcriptionMode
        self.batchCompletedAt = batchCompletedAt
        self.batchLastError = batchLastError
        self.batchLastAttemptAt = batchLastAttemptAt
        self.batchAttemptCount = batchAttemptCount
        self.batchDiscardedAt = batchDiscardedAt
        self.batchFailureKind = batchFailureKind
        self.batchLanguageDetectionMode = batchLanguageDetectionMode
        self.batchSelectedLocaleIdentifier = batchSelectedLocaleIdentifier
        self.batchAutomaticLanguageCandidatesJSON = batchAutomaticLanguageCandidatesJSON
        self.processingJSON = processingJSON
    }
}
