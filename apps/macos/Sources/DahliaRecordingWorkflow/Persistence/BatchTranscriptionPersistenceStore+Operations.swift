import DahliaDomain
import DahliaFoundation
import Foundation

package extension BatchTranscriptionPersistenceStore {
    func ensureTranscript(meetingId: UUID) async throws {
        try await TextContentAccess.ensure(entity: .transcript, id: meetingId, dbQueue: database)
    }

    func withTranscriptContent<T: Sendable>(meetingId: UUID, operation: @Sendable () async throws -> T) async throws -> T {
        try await TextContentAccess.withContent(meetingId: meetingId, entities: [.transcript], dbQueue: database, operation: operation)
    }

    func complete(
        sessionId: UUID,
        meetingId: UUID,
        records: [TranscriptContent],
        completedAt: Date,
        replacingMeeting: Bool,
        expectedTranscriptId: UUID?,
        expectedSessions: [RecordingSessionRecord],
        runs: [TranscriptMetadata.Run]
    ) throws {
        try BatchTranscriptionPersistence.complete(
            sessionId: sessionId,
            meetingId: meetingId,
            records: records,
            completedAt: completedAt,
            dbQueue: database,
            replacingMeeting: replacingMeeting,
            expectedTranscriptId: expectedTranscriptId,
            expectedSessions: expectedSessions,
            runs: runs
        )
    }

    func confirm(
        sessionId: UUID,
        processing: RecordingProcessing?,
        expectedProcessingJobID: UUID?,
        languageSelection: BatchTranscriptionLanguageSelection,
        automaticLanguageCandidates: BatchLanguageDetectionCandidateSnapshot?
    ) async throws -> BatchTranscriptionConfirmationService.Result {
        try await BatchTranscriptionConfirmationService.confirm(
            sessionId: sessionId,
            processing: processing,
            expectedProcessingJobID: expectedProcessingJobID,
            languageSelection: languageSelection,
            automaticLanguageCandidates: automaticLanguageCandidates,
            dbQueue: database
        )
    }

    func confirmRetranscription(
        sessionIds: [UUID],
        processing: RecordingProcessing?,
        processingSessionID: UUID?,
        languageSelection: BatchTranscriptionLanguageSelection,
        automaticLanguageCandidates: BatchLanguageDetectionCandidateSnapshot?
    ) async throws -> BatchTranscriptionConfirmationService.Result {
        try await BatchTranscriptionConfirmationService.confirmRetranscription(
            sessionIds: sessionIds,
            processing: processing,
            processingSessionID: processingSessionID,
            languageSelection: languageSelection,
            automaticLanguageCandidates: automaticLanguageCandidates,
            dbQueue: database
        )
    }
}
