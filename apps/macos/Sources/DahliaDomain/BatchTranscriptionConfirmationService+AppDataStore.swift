import DahliaFoundation
import Foundation

package extension BatchTranscriptionConfirmationService {
    static func confirm(
        sessionId: UUID,
        processing: RecordingProcessing? = nil,
        expectedProcessingJobID: UUID? = nil,
        languageSelection: BatchTranscriptionLanguageSelection,
        automaticLanguageCandidates: BatchLanguageDetectionCandidateSnapshot?,
        dbQueue: AppDataStore
    ) async throws -> Result {
        try await confirm(
            sessionId: sessionId,
            processing: processing,
            expectedProcessingJobID: expectedProcessingJobID,
            languageSelection: languageSelection,
            automaticLanguageCandidates: automaticLanguageCandidates,
            dbQueue: dbQueue.writer
        )
    }

    static func cancelRetranscription(sessionIds: [UUID], dbQueue: AppDataStore) async throws -> UUID {
        try await cancelRetranscription(sessionIds: sessionIds, dbQueue: dbQueue.writer)
    }
}
