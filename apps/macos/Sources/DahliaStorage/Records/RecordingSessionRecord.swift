import DahliaFoundation
import Foundation
import GRDB

extension RecordingSessionRecord: FetchableRecord, PersistableRecord {
    package static let databaseTableName = "recording_sessions"
    package static let hasRecordingEvidenceSQL = """
    (
        recording_sessions.endedAt IS NOT NULL
        OR recording_sessions.duration IS NOT NULL
        OR EXISTS (
            SELECT 1
            FROM transcript_segments
            WHERE transcript_segments.sessionId = recording_sessions.id
        )
        OR EXISTS (
            SELECT 1
            FROM recording_audio_segments
            WHERE recording_audio_segments.recordingSessionId = recording_sessions.id
              AND recording_audio_segments.sealedFrameCount > 0
        )
    )
    """

    package static func hasActiveRecording(workspaceId: UUID, in db: Database) throws -> Bool {
        try Bool.fetchOne(db, sql: """
        SELECT EXISTS (
            SELECT 1 FROM recording_sessions s JOIN meetings m ON m.id = s.meetingId
            WHERE m.workspace_id = ? AND s.endedAt IS NULL
        )
        """, arguments: [workspaceId]) ?? false
    }
}
