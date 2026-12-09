import DahliaDomain
import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB

/// Batch transcript transactions; recognition, queueing, and progress stay in the workflow.
package struct BatchTranscriptionPersistenceStore: Sendable {
    let database: any WriteDatabase
    package init(database: any WriteDatabase) { self.database = database }
    package var audioMetadata: RecordingAudioMetadataStore { RecordingAudioMetadataStore(database: database) }

    package struct Job: Sendable {
        package let session: RecordingSessionRecord
        package let meeting: MeetingRecord
        package let workspace: WorkspaceRecord
        package let projectName: String

        package init(session: RecordingSessionRecord, meeting: MeetingRecord, workspace: WorkspaceRecord, projectName: String) {
            self.session = session
            self.meeting = meeting
            self.workspace = workspace
            self.projectName = projectName
        }
    }

    package func recoverInterruptedTranscripts(cutoff: Date) async throws {
        try await database.write { db in
            for record in try TranscriptRecord.filter(sql: "sessionId IS NOT NULL AND json_extract(infoJSON, '$.endedAt') IS NULL").fetchAll(db) {
                let info = try record.info
                guard info.endedAt == nil, let sessionId = record.sessionId,
                      let session = try RecordingSessionRecord.fetchOne(db, key: sessionId),
                      session.startedAt < cutoff else { continue }
                let lastTranscriptDate = try Date.fetchOne(
                    db,
                    sql: "SELECT MAX(COALESCE(endedAt, startedAt)) FROM transcript_segments WHERE sessionId = ?",
                    arguments: [sessionId]
                )
                let endedAt = session.endedAt ?? min(cutoff, max(session.startedAt, lastTranscriptDate ?? session.updatedAt))
                _ = try RecordingSessionCompletionWriter.finish(.init(
                    recordingSessionId: sessionId,
                    meetingId: record.meetingId,
                    endedAt: endedAt,
                    duration: session.duration ?? max(
                        0,
                        endedAt.timeIntervalSince(session.startedAt)
                    ),
                    updatedAt: cutoff,
                    meetingStatus: nil,
                    interrupted: true
                ), in: db)
            }

        }
    }

    package func interruptQueuedSessions() async throws -> [UUID] {
        try await database.write { db in
            let ids = try UUID.fetchAll(
                db,
                sql: """
                SELECT id FROM recording_sessions
                WHERE transcriptionMode = ?
                  AND batchDiscardedAt IS NULL
                  AND batchLastAttemptAt IS NOT NULL
                  AND (batchCompletedAt IS NULL OR batchLastAttemptAt > batchCompletedAt)
                  AND batchLastError IS NULL
                """,
                arguments: [TranscriptionMode.batch.rawValue]
            )
            guard !ids.isEmpty else { return ids }
            var updateArguments: StatementArguments = [
                L10n.batchTranscriptionInterrupted,
                BatchFailureKind.transcriptionInterrupted.rawValue,
                Date.now,
            ]
            updateArguments += StatementArguments(ids)
            try db.execute(
                sql: """
                UPDATE recording_sessions
                SET batchLastError = ?, batchFailureKind = ?, updatedAt = ?
                WHERE id IN (\(ids.map { _ in "?" }.joined(separator: ", ")))
                """,
                arguments: updateArguments
            )
            return ids

        }
    }

    package func transcriptionInput(job: Job) async throws -> (id: UUID?, replacingMeeting: Bool, sessions: [RecordingSessionRecord]) {
        try await database.read { db in
            let current = try TranscriptRecord.current(job.meeting.id, in: db)
            let hasText = try TranscriptSegmentRecord.filter(Column("meetingId") == job.meeting.id).fetchCount(db) > 0
            let requiresReplacement = job.session.isBatchRetranscriptionPending
                || (hasText && current?.metadata?.usesAppleModel("apple-speech") != true)
            let meetingSessions = requiresReplacement ? try RecordingSessionRecord.filter(Column("meetingId") == job.meeting.id)
                .filter(Column("batchDiscardedAt") == nil).order(Column("startedAt"), Column("id")).fetchAll(db) : [job.session]
            let sessions = job.session.isBatchRetranscriptionPending
                ? meetingSessions.filter(\.isBatchRetranscriptionPending)
                : meetingSessions
            let replacingMeeting = requiresReplacement && sessions.count == meetingSessions.count
            guard !requiresReplacement || sessions.allSatisfy({ $0.transcriptionMode == .batch && $0.endedAt != nil }) else {
                throw TranscriptVersionError.fullTranscriptionUnavailable
            }
            if replacingMeeting {
                try BatchTranscriptionPersistence.validateReplacementCoverage(meetingID: job.meeting.id, sessions: sessions, in: db)
            }
            return (id: current?.id, replacingMeeting: replacingMeeting, sessions: sessions)

        }
    }
}
