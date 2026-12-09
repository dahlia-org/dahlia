import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB

/// Attempt-checked summary transactions; execution and UI progress stay outside persistence.
package struct SummaryExecutionStore: Sendable {
    private let database: any DatabaseWriter
    package init(database: any DatabaseWriter) { self.database = database }

    package func processing(sessionID: UUID?, jobID: UUID) async throws -> RecordingProcessing? {
        try await database.read { db in
            let saved = try sessionID.flatMap { try RecordingProcessing.load(sessionID: $0, in: db) }
            guard sessionID == nil || (saved?.id == jobID && saved?.stage != .cancelled) else { throw CancellationError() }
            return saved

        }
    }

    package func beginSummary(
        meetingId: UUID,
        sessionID: UUID?,
        jobID: UUID,
        processing: RecordingProcessing?
    ) async throws -> SummaryGenerationExpectation {
        try await database.write { db in
            let expected = try processing?.summaryExpectation ?? SummaryGenerationExpectation(
                summaryDocument: SummaryBodyRecord.fetchOne(db, key: meetingId)?.document,
                transcriptID: TranscriptRecord.current(meetingId, in: db)?.id,
                recordingSessionID: sessionID, jobID: jobID
            )
            try expected.validate(meetingID: meetingId, in: db)
            if let sessionID {
                guard var saved = try RecordingProcessing.load(sessionID: sessionID, in: db), saved.id == jobID,
                      saved.stage != .cancelled else { throw CancellationError() }
                saved.summaryExpectation = expected
                saved.stage = .summarizing
                try saved.save(sessionID: sessionID, in: db)
            }
            return expected

        }
    }

    package func saveGeneratedSummary(
        meetingId: UUID,
        sessionID: UUID,
        expectation: SummaryGenerationExpectation,
        generatedSummary: GeneratedSummary
    ) async throws {
        try await database.write { db in
            try expectation.validate(meetingID: meetingId, in: db)
            guard var processing = try RecordingProcessing.load(sessionID: sessionID, in: db) else { throw CancellationError() }
            processing.generatedSummary = generatedSummary
            processing.stage = .saving
            try processing.save(sessionID: sessionID, in: db)

        }
    }

    package func previousExport(meetingId: UUID) async throws -> (workspaceID: UUID?, relativePath: String?) {
        try await database.read { db in
            try (
                workspaceID: MeetingRecord.fetchOne(db, key: meetingId)?.workspaceId,
                relativePath: SummaryExportRecord.fetchOne(meetingId: meetingId, type: .workspace, in: db)?.workspaceRelativePath
            )

        }
    }

    package func workspace(meetingId: UUID) async throws -> WorkspaceRecord? {
        try await database.read { db in
            guard let workspaceID = try MeetingRecord.fetchOne(db, key: meetingId)?.workspaceId else { return nil }
            return try WorkspaceRecord.fetchOne(db, key: workspaceID)

        }
    }
}
