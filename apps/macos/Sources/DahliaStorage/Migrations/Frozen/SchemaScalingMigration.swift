import DahliaFoundation
import GRDB

/// Keeps writes and history reads flat as tables grow: drops indexes that begin another index, indexes every foreign key,
/// and adds the chat indexes and learning-review positions that bound what a long thread reads.
package enum SchemaScalingMigration {
    package static func migrate(in db: Database) throws {
        try db.execute(sql: """
        DROP INDEX IF EXISTS transcript_segments_on_meetingId;
        DROP INDEX IF EXISTS recording_audio_segments_on_source_index;
        DROP INDEX IF EXISTS recording_audio_files_on_recordingSessionId;
        DROP INDEX IF EXISTS recording_sessions_on_meetingId;
        DROP INDEX IF EXISTS meetings_on_projectId;
        DROP INDEX IF EXISTS meetings_on_workspace_id_createdAt;
        DROP INDEX IF EXISTS instructions_on_workspace_id_name;
        DROP INDEX IF EXISTS sync_relation_identity;

        CREATE INDEX chat_items_fresh_session ON chat_items(threadID, seq) WHERE json_extract(data, '$.freshSession') = 1;
        CREATE INDEX chat_items_requests ON chat_items(threadID, seq, createdAt, id)
            WHERE json_extract(data, '$.type') = 'message' AND json_extract(data, '$.role') IN ('user', 'assistant');
        """)
        if try !db.columns(in: "agent_reviews").contains(where: { $0.name == "throughSeq" }) {
            try db.execute(sql: "ALTER TABLE agent_reviews ADD COLUMN throughSeq INTEGER")
        }
        // Every foreign key gets an index, so deleting a parent never scans the child table (v68 indexes its own tables).
        // Some upgrade paths never created the older sync and archive tables.
        for (name, table, columns) in [
            ("agent_reviews_on_threadID_kind_status_throughSeq", "agent_reviews", "threadID, kind, status, throughSeq"),
            ("chat_schedules_on_threadID", "chat_schedules", "threadID"),
            ("document_local_archives_on_workspace_id", "document_local_archives", "workspace_id"),
            ("document_private_copies_on_workspace_id_meetingId", "document_private_copies", "workspace_id, meetingId"),
            ("documents_on_workspace_id_meetingId", "documents", "workspace_id, meetingId"),
            ("recording_archives_on_workspace_id", "recording_archives", "workspace_id"),
            ("recording_audio_reconciliation_issues_on_audioSegmentId", "recording_audio_reconciliation_issues", "audioSegmentId"),
            ("sync_initial_builds_on_connectionId", "sync_initial_builds", "connectionId"),
            ("sync_initial_builds_on_importId", "sync_initial_builds", "importId"),
            ("sync_reconciliations_on_connectionId", "sync_reconciliations", "connectionId"),
            ("sync_transactions_on_connectionId", "sync_transactions", "connectionId"),
            ("workspace_import_destinations_on_connectionId", "workspace_import_destinations", "connectionId"),
            ("workspaces_on_databricksConnectionId", "workspaces", "databricksConnectionId"),
        ] where try db.tableExists(table) {
            try db.execute(sql: "CREATE INDEX IF NOT EXISTS \(name) ON \(table)(\(columns))")
        }
        // The last item each kind of learning review finished reading; -1 reads a thread from its start.
        let threadColumns = try Set(db.columns(in: "chat_threads").map(\.name))
        for column in ["memoryReviewedSeq", "skillReviewedSeq"] where !threadColumns.contains(column) {
            try db.execute(sql: "ALTER TABLE chat_threads ADD COLUMN \(column) INTEGER NOT NULL DEFAULT -1")
        }
    }
}
