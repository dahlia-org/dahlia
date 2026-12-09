import DahliaDomain
import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB

package extension PostRecordingRecoveryStore {
    func cancel(sessionID: UUID, expectedJobID: UUID) async throws -> RecordingProcessing {
        try await database.write { db in
            guard var processing = try RecordingProcessing.load(sessionID: sessionID, in: db),
                  processing.id == expectedJobID else { throw CancellationError() }
            if processing.transcriptionOnly == true {
                _ = try BatchTranscriptionConfirmationService.cancelRetranscription(
                    sessionIds: processing.sessionIDs.isEmpty ? [sessionID] : processing.sessionIDs, in: db
                )
            } else {
                processing.stage = .cancelled
                processing.error = nil
                try processing.save(sessionID: sessionID, in: db)
                try db.execute(
                    sql: "UPDATE recording_sessions SET batchLastError = ? WHERE id = ? AND batchCompletedAt IS NULL",
                    arguments: [L10n.processingCancelled, sessionID]
                )
            }
            return processing

        }
    }

    func dismissFailure(sessionID: UUID, expectedJobID: UUID) async throws {
        try await database.write { db in
            // Notifications can outlive a meeting deleted by the user.
            guard var processing = try RecordingProcessing.load(sessionID: sessionID, in: db) else { return }
            guard processing.id == expectedJobID,
                  processing.stage == .failed || processing.stage == .cancelled else { throw CancellationError() }
            processing.failureDismissed = true
            try processing.save(sessionID: sessionID, in: db)

        }
    }

    func retry(sessionID: UUID, expectedJobID: UUID, generationSettings: SummaryGenerationSettings) async throws {
        try await database.write { db in
            guard var processing = try RecordingProcessing.load(sessionID: sessionID, in: db),
                  processing.id == expectedJobID,
                  processing.stage == .failed || processing.stage == .cancelled else { throw CancellationError() }
            processing.summaryMode = .local
            processing.generationSettings = generationSettings
            processing.prepareRetry()
            try processing.save(sessionID: sessionID, in: db)
            if processing.transcriptionOnly == true {
                for id in processing.sessionIDs {
                    try db.execute(
                        sql: "UPDATE recording_sessions SET batchLastError = NULL, batchFailureKind = NULL WHERE id = ?",
                        arguments: [id]
                    )
                }
            }

        }
    }

    func update(sessionID: UUID, expectedJobID: UUID, stage: RecordingProcessing.Stage, error: String?) async throws {
        try await RecordingProcessingStore(database: database).update(sessionID: sessionID, expectedJobID: expectedJobID, stage: stage, error: error)
    }
}
