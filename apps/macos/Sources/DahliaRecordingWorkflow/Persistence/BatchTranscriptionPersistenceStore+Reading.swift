import DahliaDomain
import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB

package extension BatchTranscriptionPersistenceStore {
    func needsArchive(sessionId: UUID) async throws -> Bool {
        try await database.read { db in
            try RecordingAudioSegmentRecord.filter(Column("recordingSessionId") == sessionId)
                .filter(Column("purgeRequestedAt") == nil)
                .filter(![RecordingAudioSegmentState.purgePending.rawValue, RecordingAudioSegmentState.purged.rawValue].contains(Column("state")))
                .fetchCount(db) == 0

        }
    }

    func job(sessionId: UUID) throws -> Job {
        try database.read { db in
            guard let session = try RecordingSessionRecord.fetchOne(db, key: sessionId),
                  let meeting = try MeetingRecord.fetchOne(db, key: session.meetingId),
                  let workspace = try WorkspaceRecord.fetchOne(db, key: meeting.workspaceId) else {
                throw CocoaError(.fileNoSuchFile)
            }
            let projectName: String = if let projectId = meeting.projectId,
                                         let project = try ProjectRecord.fetchResolved(id: projectId, in: db) {
                project.path
            } else {
                ""
            }
            let segmentCount = try RecordingAudioSegmentRecord
                .filter(Column("recordingSessionId") == sessionId)
                .fetchCount(db)
            guard try segmentCount > 0 || RecordingArchiveRecord.isAvailable(sessionId: sessionId, in: db) else {
                throw CocoaError(.fileNoSuchFile)
            }
            return Job(
                session: session,
                meeting: meeting,
                workspace: workspace,
                projectName: projectName
            )

        }
    }

    func exportContext(meetingId: UUID) throws -> ([TranscriptContent], [RecordingSessionRecord]) {
        try database.read { db in
            let segments = try TextContentAccess.transcript(meetingId: meetingId, in: db)
            let sessions = try RecordingSessionRecord
                .filter(Column("meetingId") == meetingId)
                .order(Column("offsetSeconds").asc, Column("startedAt").asc)
                .fetchAll(db)
            return (segments, sessions)

        }
    }

    func meetingId(sessionId: UUID) throws -> UUID {
        try database.read { db in
            guard let meetingId = try UUID.fetchOne(
                db,
                sql: "SELECT meetingId FROM recording_sessions WHERE id = ?",
                arguments: [sessionId]
            ) else {
                throw CocoaError(.fileNoSuchFile)
            }
            return meetingId

        }
    }

    func expiredAudioSessionIDs(cutoff: Date) async throws -> [UUID] {
        try await database.read { db in
            try UUID.fetchAll(
                db,
                sql: """
                SELECT sessions.id
                FROM recording_sessions AS sessions
                WHERE sessions.transcriptionMode = ?
                  AND sessions.batchCompletedAt IS NOT NULL
                  AND sessions.batchDiscardedAt IS NULL
                  AND sessions.endedAt IS NOT NULL
                  AND sessions.endedAt <= ?
                  AND sessions.batchCompletedAt <= ?
                  AND (
                      sessions.batchLastAttemptAt IS NULL
                      OR sessions.batchLastAttemptAt <= sessions.batchCompletedAt
                  )
                  AND (EXISTS (
                      SELECT 1 FROM recording_audio_segments AS segments
                      WHERE segments.recordingSessionId = sessions.id
                        AND segments.state != ?
                  ) OR EXISTS (SELECT 1 FROM recording_archives a WHERE a.sessionId = sessions.id AND a.preparedJSON <> '{}'))
                  AND NOT EXISTS (
                      SELECT 1 FROM recording_audio_segments AS segments
                      WHERE segments.recordingSessionId = sessions.id
                        AND segments.state = ?
                  )
                """,
                arguments: [
                    TranscriptionMode.batch.rawValue,
                    cutoff,
                    cutoff,
                    RecordingAudioSegmentState.purged.rawValue,
                    RecordingAudioSegmentState.failed.rawValue,
                ]
            )

        }
    }
}
