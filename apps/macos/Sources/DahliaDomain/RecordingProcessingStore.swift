import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB

/// Changes a persisted operation only while its attempt identity is current.
package struct RecordingProcessingStore: Sendable {
    let database: DatabaseWriteAccess
    let reader: DatabaseReadAccess

    package init(database: any DatabaseWriter) {
        self.database = DatabaseWriteAccess(writer: database)
        self.reader = DatabaseReadAccess(reader: database)
    }

    package func update(
        sessionID: UUID,
        expectedJobID: UUID,
        stage: RecordingProcessing.Stage,
        error: String? = nil
    ) async throws {
        try await database.write { db in
            guard var processing = try RecordingProcessing.load(sessionID: sessionID, in: db),
                  processing.id == expectedJobID else { throw CancellationError() }
            if processing.stage == .cancelled { return }
            if stage == .failed, processing.stage != .failed { processing.failedStage = processing.stage }
            processing.stage = stage
            processing.error = error
            try processing.save(sessionID: sessionID, in: db)
            if stage == .failed, processing.transcriptionOnly == true {
                for id in processing.sessionIDs {
                    try db.execute(
                        sql: "UPDATE recording_sessions SET batchLastError = ?, batchFailureKind = ?, updatedAt = ? " +
                            "WHERE id = ? AND batchDiscardedAt IS NULL AND batchLastAttemptAt > batchCompletedAt",
                        arguments: [error ?? L10n.recordingProcessingFailed, BatchFailureKind.transcription, Date.now, id]
                    )
                }
            }
            if stage == .cancelled {
                try db.execute(
                    sql: "UPDATE recording_sessions SET batchLastError = ? WHERE id = ? AND batchCompletedAt IS NULL",
                    arguments: [L10n.processingCancelled, sessionID]
                )
            }
        }
    }
}
