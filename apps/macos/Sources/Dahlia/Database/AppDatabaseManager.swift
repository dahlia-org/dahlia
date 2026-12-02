// Migration order and helpers remain colocated so the complete schema history can be audited sequentially.
// swiftlint:disable file_length

import DahliaMeetingAccess
import DahliaRuntimeSupport
import Foundation
import GRDB

/// アプリ全体で単一の SQLite データベースを管理する。
/// 正アプリは `Application Support/Dahlia`、`run-dev.sh` は分離した開発プロファイルに配置する。
///
/// アプリは WAL の `DatabasePool` を使い、画面の読み取りと観測を確定文字起こしの書き込みや索引の再構築と並行させる。
/// 起動時に別プロセスとの競合で WAL へ切り替えられない場合は、起動を優先して 1 本の `DatabaseQueue` で動かし、次回起動で再試行する。
final class AppDatabaseManager: Sendable {
    let dbQueue: any DatabaseWriter
    let searchIndexer: BackgroundJobWorker

    /// アプリケーションサポートディレクトリに DB を作成・オープンする。
    convenience init(onMigration: (@Sendable () -> Void)? = nil) throws {
        try self.init(path: Self.databaseURL.path, usesDatabasePool: true, onMigration: onMigration)
        let directory = DahliaApplicationSupport.currentDirectoryURL
        let writer = dbQueue
        Task.detached(priority: .utility) {
            // SQLite's advice for long-lived connections: refresh planner statistics once after opening. The limit keeps
            // the scan of each index short, so the writer is held for milliseconds even on a large database.
            do {
                try await writer.writeWithoutTransaction { try $0.execute(sql: "PRAGMA analysis_limit=400; PRAGMA optimize=0x10002") }
            } catch {
                AppLogger(category: "Database").error("Planner statistics refresh failed; will retry on next launch")
            }
            do {
                try RetiredEmbeddingModelCleanup.remove(from: directory)
            } catch {
                AppLogger(category: "ModelCleanup")
                    .error("Retired embedding model cleanup failed; will retry on next launch")
            }
        }
    }

    init(
        path: String,
        usesDatabasePool: Bool = false,
        onMigration: (@Sendable () -> Void)? = nil,
        screenshotAnalyzer: any ScreenshotAnalyzing = ScreenshotAnalysisService(),
        searchFailureReporter: @escaping BackgroundJobWorker.FailureReporter = { ErrorReportingService.captureSearchFailure($0) }
    ) throws {
        if path != ":memory:" {
            let dbURL = URL(fileURLWithPath: path)
            try FileManager.default.createDirectory(
                at: dbURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
        }
        let configuration = Self.configuration()
        dbQueue = if usesDatabasePool, path != ":memory:",
                     let pool = try? DatabasePool(path: path, configuration: configuration) {
            pool
        } else {
            try DatabaseQueue(path: path, configuration: configuration)
        }
        let copiesMigratedSchema = path == ":memory:" && onMigration == nil
        if copiesMigratedSchema {
            try Self.migratedInMemoryDatabase.get().backup(to: dbQueue)
        } else {
            if let onMigration,
               try dbQueue.read({
                   try !Self.migrator.hasCompletedMigrations($0) }) {
                onMigration()
            }
            let recoveryPath = URL(fileURLWithPath: path).appendingPathExtension("recovered-recordings").path
            if try dbQueue.read({
                try OrphanedRecordingRecovery.isNeeded(in: $0) }) {
                try dbQueue.write {
                    try OrphanedRecordingRecovery.prepare(in: $0, recoveryPath: recoveryPath)
                }
            }
            try Self.migrator.migrate(dbQueue)
            if try dbQueue.read({
                try OrphanedRecordingRecovery.needsFinalization(in: $0) }) {
                try dbQueue.write {
                    try OrphanedRecordingRecovery.finish(in: $0)
                }
            }
        }
        searchIndexer = BackgroundJobWorker(
            dbQueue: dbQueue,
            screenshotAnalyzer: screenshotAnalyzer,
            failureReporter: searchFailureReporter
        )
        if path != ":memory:" {
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o600],
                ofItemAtPath: path
            )
        }
    }

    static func configuration() -> Configuration {
        var configuration = Configuration()
        configuration.busyMode = .timeout(5)
        configuration.prepareDatabase { db in
            try SearchFTS5Tokenizer.register(in: db)
            try db.execute(sql: """
            CREATE TEMP TABLE workspace_transfer_fences (
                workspaceId BLOB PRIMARY KEY NOT NULL,
                token BLOB NOT NULL,
                generation INTEGER NOT NULL DEFAULT 0,
                blocksRemoteChanges INTEGER NOT NULL DEFAULT 0
            )
            """)
        }
        return configuration
    }

    private static let migratedInMemoryDatabase: Result<any DatabaseWriter, Error> = Result {
        let database = try DatabaseQueue(configuration: configuration())
        try migrator.migrate(database)
        return database
    }

    /// Creates a database file by copying the migrated schema instead of replaying every migration.
    ///
    /// The copy replaces the whole file, so the path must be one the caller creates and nothing else opens,
    /// such as a temporary file. Every other file goes through `init(path:)`.
    static func migratedFile(path: String, usesDatabasePool: Bool = false) throws -> AppDatabaseManager {
        guard !FileManager.default.fileExists(atPath: path) else { throw CocoaError(.fileWriteFileExists) }
        try migratedInMemoryDatabase.get().backup(to: DatabaseQueue(path: path))
        return try AppDatabaseManager(path: path, usesDatabasePool: usesDatabasePool)
    }

    func close() throws {
        try dbQueue.close()
    }

    /// DB ファイルの URL。
    nonisolated static var databaseURL: URL {
        DahliaApplicationSupport.currentDirectoryURL
            .appending(path: "dahlia.sqlite")
    }

    static let migrator: DatabaseMigrator = {
        var migrator = releasedMigrator
        DocumentsAndSyncMigration.register(in: &migrator)
        migrator.registerMigration("v55_serverContentRetention", merging: ["v54_serverContentRetention"]) { db, applied in
            guard !applied.contains("v54_serverContentRetention") else { return }
            let now = Date()
            if try db.tableExists("sync_content_state") {
                try db.execute(
                    sql: "UPDATE sync_content_state SET lastAccessedAt = ? WHERE complete = 1 AND lastAccessedAt IS NULL",
                    arguments: [now]
                )
            }
            if try db.tableExists("documents") {
                try db.execute(
                    sql: "UPDATE documents SET lastAccessedAt = ? WHERE resident = 1 AND lastAccessedAt IS NULL",
                    arguments: [now]
                )
            }
        }
        // Degenerate image analysis saved control characters. Local Accounts only: Server copies follow their canonical record.
        // The file_text_bodies triggers requeue search indexing for each cleaned screenshot.
        migrator.registerMigration("v56_screenshotTextControlCharacters") { db in
            guard try db.tableExists("file_text_bodies") else { return }
            let pattern = "*[\u{01}-\u{08}\u{0B}\u{0C}\u{0E}-\u{1F}\u{7F}]*"
            let columns: [(name: String, normalize: (String) -> String)] = [
                ("ocrText", ScreenshotAnalysis.normalizedOCRText),
                ("caption", ScreenshotAnalysis.normalizedCaption),
            ]
            for column in columns {
                let rows = try Row.fetchAll(db, sql: """
                SELECT t.fileId, t.\(column.name) AS text FROM file_text_bodies t
                JOIN files f ON f.id = t.fileId JOIN workspaces w ON w.id = f.workspace_id
                WHERE w.accountConnectionId IS NULL AND t.\(column.name) GLOB ?
                """, arguments: [pattern])
                for row in rows {
                    try db.execute(
                        sql: "UPDATE file_text_bodies SET \(column.name) = ? WHERE fileId = ?",
                        arguments: [column.normalize(row["text"]), row["fileId"] as UUID]
                    )
                }
            }
        }
        // One table for every signed-in account: Dahlia Servers (`kind = 'dahlia'`, the former connections) and
        // Databricks workspaces. The discovery error cache goes with the paused sync release. A Databricks account's
        // workspaces keep `accountConnectionId` nil, so they never sync, and return to the Local Account with the account.
        // Development builds that ran `v57_accounts` renamed the table without rewriting the tables that reference it.
        migrator.registerMigration("v57_accountsTable", merging: ["v57_accounts"]) { db, applied in
            let legacyAlter = try Bool.fetchOne(db, sql: "PRAGMA legacy_alter_table") ?? false
            // OFF makes SQLite rewrite the foreign keys that name the renamed table. It also checks every trigger, so
            // they are set aside and recreated unchanged, as `WorkspaceNamingMigration` does; a failure rolls back.
            try db.execute(sql: "PRAGMA legacy_alter_table = OFF")
            defer { try? db.execute(sql: "PRAGMA legacy_alter_table = \(legacyAlter ? "ON" : "OFF")") }
            let triggers = try Row.fetchAll(db, sql: "SELECT name, sql FROM sqlite_master WHERE type = 'trigger'")
            for trigger in triggers {
                let name: String = trigger["name"]
                try db.execute(sql: "DROP TRIGGER \(name.quotedDatabaseIdentifier)")
            }
            if applied.contains("v57_accounts") {
                // Renaming away and back rewrites every reference; the result matches a fresh database's schema text.
                try db.execute(sql: """
                ALTER TABLE accounts RENAME TO dahlia_account_connections;
                ALTER TABLE dahlia_account_connections RENAME TO accounts;
                """)
            } else {
                // Tests of early schemas run every migration on a database with only some tables.
                if try db.tableExists("dahlia_account_connections") {
                    try db.execute(sql: """
                    ALTER TABLE dahlia_account_connections RENAME TO accounts;
                    ALTER TABLE accounts DROP COLUMN syncDiscoveryErrorJSON;
                    ALTER TABLE accounts ADD COLUMN kind TEXT NOT NULL DEFAULT 'dahlia';
                    ALTER TABLE accounts ADD COLUMN email TEXT;
                    ALTER TABLE accounts ADD COLUMN workspaceID TEXT;
                    """)
                }
                if try db.tableExists("workspaces") {
                    // Quoted like SQLite writes a renamed table, so every upgrade path ends with the same schema text.
                    try db.execute(sql: """
                    ALTER TABLE workspaces ADD COLUMN databricksConnectionId BLOB REFERENCES "accounts"(id) ON DELETE SET NULL
                    """)
                }
            }
            for trigger in triggers {
                if let sql: String = trigger["sql"] {
                    try db.execute(sql: sql)
                }
            }
        }

        migrator.registerMigration("v58_searchDictionaries") { db in
            try db.execute(sql: """
            CREATE TABLE search_dictionary_configuration (
                id INTEGER PRIMARY KEY CHECK(id IN (1, 2)),
                dictionaryPath TEXT,
                userDictionaryPath TEXT,
                userDictionaryName TEXT
            );
            INSERT INTO search_dictionary_configuration(id) VALUES(1), (2);
            """)
        }

        migrator.registerMigration("v59_chatHistory") { db in
            try ChatHistoryMigration.migrate(in: db)
        }

        migrator.registerMigration("v60_meetingDisplayIndexes") { db in
            // A project's page seeks its own meetings in display order, and text availability is looked up by entity alone.
            if try db.tableExists("meetings"), try db.columns(in: "meetings").contains(where: { $0.name == "workspace_id" }) {
                try db.execute(sql: """
                CREATE INDEX IF NOT EXISTS meetings_on_workspace_id_projectId_recordingStartedAt_createdAt_id
                ON meetings(workspace_id, projectId, COALESCE(recordingStartedAt, createdAt), id)
                """)
            }
            if try db.tableExists("sync_content_state") {
                try db.execute(sql: "CREATE INDEX IF NOT EXISTS sync_content_state_on_entity_entityId ON sync_content_state(entity, entityId)")
            }
        }

        migrator.registerMigration("v61_summaryHistory") { db in
            try SummaryHistoryMigration.migrate(in: db)
        }

        migrator.registerMigration("v62_accountChatThreads") { db in
            // ALTER validates unrelated triggers too; preserve them unchanged, as in the account-table migration.
            let triggers = try Row.fetchAll(db, sql: "SELECT name, sql FROM sqlite_master WHERE type = 'trigger'")
            for trigger in triggers {
                let name: String = trigger["name"]
                try db.execute(sql: "DROP TRIGGER \(name.quotedDatabaseIdentifier)")
            }
            try db.execute(sql: """
            DROP INDEX chat_threads_listing;
            ALTER TABLE chat_threads DROP COLUMN workspaceID;
            CREATE INDEX chat_threads_listing ON chat_threads(accountID, updatedAt DESC, id DESC);
            """)
            for trigger in triggers {
                let sql: String = trigger["sql"]
                try db.execute(sql: sql)
            }
        }

        migrator.registerMigration("v63_chatRuns") { db in
            try ChatRunMigration.migrate(in: db)
        }

        migrator.registerMigration("v64_agentLearning") { db in
            try AgentLearningMigration.migrate(in: db)
        }

        migrator.registerMigration("v65_chatRunPresentation") { db in
            try addColumnIfNeeded(in: db, table: "chat_runs", column: "startedAt", type: .datetime)
            try addColumnIfNeeded(in: db, table: "chat_runs", column: "completedAt", type: .datetime)
            try addColumnIfNeeded(in: db, table: "chat_runs", column: "requestedByRunID", type: .blob)
            try db.execute(sql: "CREATE INDEX IF NOT EXISTS chat_items_run ON chat_items(threadID, runID, seq)")
            try db
                .execute(
                    sql: "CREATE INDEX IF NOT EXISTS chat_items_conversation ON chat_items(threadID, seq) WHERE \(ChatItemRecord.conversationPredicate())"
                )
        }

        migrator.registerMigration("v66_skillCurator") { db in
            try SkillCuratorMigration.migrate(in: db)
        }

        migrator.registerMigration("v67_providerAccounts") { db in
            try ProviderAccountsMigration.migrate(in: db)
        }

        migrator.registerMigration("v68_alwaysOnAgent") { db in
            try AlwaysOnAgentMigration.migrate(in: db)
            try addColumnIfNeeded(in: db, table: "chat_runs", column: "logicalSequence", type: .integer)
            try addColumnIfNeeded(in: db, table: "chat_runs", column: "executionSequence", type: .integer)
            let nextRunSequence = """
            (SELECT MAX(COALESCE((SELECT MAX(logicalSequence) FROM chat_runs), 0),
                COALESCE((SELECT MAX(executionSequence) FROM chat_runs), 0))+1)
            """
            try db.execute(sql: """
            UPDATE chat_runs SET logicalSequence=rowid WHERE logicalSequence IS NULL;
            UPDATE chat_runs SET executionSequence=logicalSequence
                WHERE executionSequence IS NULL AND (startedAt IS NOT NULL OR status IN ('running', 'waitingForUser', 'completed'));
            CREATE INDEX IF NOT EXISTS chat_runs_logical_sequence ON chat_runs(logicalSequence);
            CREATE INDEX IF NOT EXISTS chat_runs_execution_sequence ON chat_runs(executionSequence);
            CREATE INDEX IF NOT EXISTS chat_runs_logical_thread
                ON chat_runs(threadID, (status='queued' AND executionSequence IS NULL), COALESCE(executionSequence, logicalSequence), logicalSequence);
            CREATE INDEX IF NOT EXISTS chat_runs_logical_queue
                ON chat_runs(status, (status='queued' AND executionSequence IS NULL), COALESCE(executionSequence, logicalSequence), logicalSequence);
            CREATE TRIGGER IF NOT EXISTS chat_runs_assign_sequences AFTER INSERT ON chat_runs BEGIN
                UPDATE chat_runs SET logicalSequence=\(nextRunSequence) WHERE id=NEW.id AND logicalSequence IS NULL;
                UPDATE chat_runs SET executionSequence=\(nextRunSequence)
                    WHERE id=NEW.id AND executionSequence IS NULL AND status IN ('running', 'waitingForUser', 'completed');
            END;
            CREATE TRIGGER IF NOT EXISTS chat_runs_start_update AFTER UPDATE OF status ON chat_runs
            WHEN NEW.executionSequence IS NULL AND NEW.status IN ('running', 'waitingForUser', 'completed') BEGIN
                UPDATE chat_runs SET executionSequence=\(nextRunSequence) WHERE id=NEW.id;
            END;
            """)
        }

        // A thread the user put away as done for now, as T3 Code's Settled shelf; a new run brings it back.
        migrator.registerMigration("v69_chatThreadSettled") { db in
            try addColumnIfNeeded(in: db, table: "chat_threads", column: "settledAt", type: .datetime)
        }

        migrator.registerMigration("v70_schemaScaling") { db in
            try SchemaScalingMigration.migrate(in: db)
        }

        migrator.registerMigration("v71_meetingCanvases") { db in
            try MeetingCanvasRecord.createTable(in: db)
        }
        migrator.registerMigration("v72_agentTaskSettlement") { db in
            try addColumnIfNeeded(in: db, table: "agent_tasks", column: "settleRequestedAt", type: .datetime)
            try addColumnIfNeeded(in: db, table: "agent_tasks", column: "settleRequestID", type: .text)
            try addColumnIfNeeded(in: db, table: "chat_runs", column: "recoverySteerFinishID", type: .text)
            try AgentTaskSettlementMigration.migrate(in: db)
        }
        migrator.registerMigration("v73_agentTimers") { db in
            try AgentTimerMigration.migrate(in: db)
        }
        migrator.registerMigration("v74_artifacts") { db in
            try ArtifactRecord.createTable(in: db)
            try ArtifactPageRecord.createTable(in: db)
            try MeetingArtifactRecord.createTable(in: db)
        }
        return migrator
    }()

    /// Registrations shipped through v0.24.2. Keep their order and implementation intact.
    static let releasedMigrator: DatabaseMigrator = {
        var migrator = DatabaseMigrator()

        // リリース後は既存ユーザーデータを保持する。破壊的な自動再作成は行わない。
        migrator.eraseDatabaseOnSchemaChange = false

        migrator.registerMigration("v3_googleDriveFolderSchema") { db in
            try createSchema(in: db)
        }

        migrator.registerMigration("v4_instructionsSchema") { db in
            try createInstructionsTableIfNeeded(in: db)
        }

        migrator.registerMigration("v5_summaryGoogleFileId") { db in
            try addSummaryGoogleFileIdColumnIfNeeded(in: db)
        }

        migrator.registerMigration("v6_transcriptSegmentTranslation") { db in
            try addTranscriptSegmentTranslatedTextColumnIfNeeded(in: db)
        }

        migrator.registerMigration("v7_normalizeLegacyMeetingStatus") { db in
            try normalizeLegacyMeetingStatus(in: db)
        }

        migrator.registerMigration("v8_recordingSessions") { db in
            try addRecordingSessionSchemaIfNeeded(in: db)
        }

        migrator.registerMigration("v9_summaryDocument") { db in
            try addSummaryDocumentColumnIfNeeded(in: db)
        }

        migrator.registerMigration("v10_batchTranscription") { db in
            try addBatchTranscriptionSchemaIfNeeded(in: db)
        }

        migrator.registerMigration("v11_batchAudioStorageLocation") { db in
            try addBatchAudioStorageLocationIfNeeded(in: db)
        }

        migrator.registerMigration("v12_batchTranscriptionDiscard") { db in
            try addBatchDiscardedAtColumnIfNeeded(in: db)
        }

        migrator.registerMigration("v13_summaryVaultRelativePath") { db in
            try addSummaryVaultRelativePathColumnIfNeeded(in: db)
        }

        migrator.registerMigration("v14_projectDescription") { db in
            try addProjectDescriptionColumnIfNeeded(in: db)
        }

        migrator.registerMigration("v15_calendarEventIdentity") { db in
            try replaceCalendarEventSchema(in: db)
        }

        migrator.registerMigration("v16_calendarEventURL") { db in
            try moveCalendarEventURLToCanonicalTable(in: db)
        }

        migrator.registerMigration("v17_calendarEventIntegrity") { db in
            try strengthenCalendarEventIntegrity(in: db)
        }

        migrator.registerMigration("v18_segmentedRecordingAudio") { db in
            try addSegmentedRecordingAudioSchema(in: db)
        }

        migrator.registerMigration("v19_summaryExports") { db in
            try SummaryExportsMigration.migrate(in: db)
        }

        migrator.registerMigration("v20_meetingDescription") { db in
            try addMeetingDescriptionColumnIfNeeded(in: db)
        }

        migrator.registerMigration("v21_removeLegacySummaryColumns") { db in
            try LegacySummaryColumnsMigration.migrate(in: db)
        }

        migrator.registerMigration("v22_transcriptPagingIndex") { db in
            try addTranscriptPagingIndexIfNeeded(in: db)
        }

        migrator.registerMigration("v23_batchLanguageOptions") { db in
            try addBatchLanguageOptionsIfNeeded(in: db)
        }

        migrator.registerMigration("v24_projectWorkspaceHierarchy") { db in
            try ProjectHierarchyMigration.migrate(in: db)
        }

        migrator.registerMigration("v25_customerIntelligence") { db in
            try CustomerIntelligenceMigration.migrate(in: db)
        }

        migrator.registerMigration("v26_meetingSidebarPagingIndex") { db in
            try addMeetingSidebarPagingIndexIfNeeded(in: db)
        }

        migrator.registerMigration(
            "v27_customerIntelligenceWorkspace",
            foreignKeyChecks: .deferred
        ) { db in
            try CustomerIntelligenceWorkspaceMigration.migrate(in: db)
        }

        migrator.registerMigration("v28_customerIntelligenceTopicReferenceTimestamp") { db in
            try CustomerIntelligenceTopicReferenceTimestampMigration.migrate(in: db)
        }

        migrator.registerMigration(
            "v29_customerIntelligenceDirectCRUD",
            foreignKeyChecks: .deferred
        ) { db in
            try CustomerIntelligenceDirectCRUDMigration.migrate(in: db)
        }

        migrator.registerMigration("v30_organizationDescription") { db in
            try OrganizationDescriptionMigration.migrate(in: db)
        }

        migrator.registerMigration("v31_meetingConversationMetrics") { db in
            try MeetingConversationMetricsMigration.migrate(in: db)
        }

        migrator.registerMigration("v32_transcriptAudioFeatures") { db in
            try addTranscriptAudioFeatureColumnsIfNeeded(in: db)
        }

        migrator.registerMigration(
            "v33_sharedOrganizationDomains",
            foreignKeyChecks: .deferred
        ) { db in
            try SharedOrganizationDomainsMigration.migrate(in: db)
        }

        migrator.registerMigration("v34_meetingRecordingStartedAt") { db in
            try addMeetingRecordingStartedAt(in: db)
        }

        migrator.registerMigration("v35_searchDocuments") { db in
            try SearchFTS5Tokenizer.register(in: db)
            try SearchDocumentsMigration.migrate(in: db)
        }

        migrator.registerMigration("v36_summarySearch") { db in
            try SearchFTS5Tokenizer.register(in: db)
            try SummarySearchMigration.migrate(in: db)
        }

        migrator.registerMigration("v37_vectorSearch") { db in
            try VectorSearchMigration.migrate(in: db)
        }

        migrator.registerMigration("v38_screenshotOCRSearch") { db in
            try SearchFTS5Tokenizer.register(in: db)
            try ScreenshotOCRSearchMigration.migrate(in: db)
        }

        migrator.registerMigration("v39_dahliaAccountConnections") { db in
            try DahliaAccountConnectionsMigration.migrate(in: db)
        }

        migrator.registerMigration("v40_vaultAIAccounts") { db in
            try VaultAIAccountsMigration.migrate(in: db)
        }

        migrator.registerMigration("v41_vaultAISettingsBackfill") { db in
            try VaultAISettingsBackfillMigration.migrate(in: db)
        }

        // Released history: v0.21.0 through v41; v0.22.0 through v45; v0.23.0–v0.24.1 through v46.
        migrator.registerMigration("v42_localFirstSchema", foreignKeyChecks: .deferred) { db in
            try MeetingSyncMigration.migrate(in: db)
            try RetireVectorSearchMigration.migrate(in: db)
            try ScreenshotContentMigration.migrate(in: db)
            try TextContentMigration.migrate(in: db)
            try recordingArchives(in: db)
            try TranscriptVersionMigration.migrate(in: db)
            try TranscriptActivityMigration.migrate(in: db)
            try SchemaOrganizationMigration.migrate(in: db)
            try vaultRelocation(in: db)
            try addColumnIfNeeded(in: db, table: "recording_sessions", column: "processingJSON", type: .text)
            try addColumnIfNeeded(in: db, table: "meetings", column: "calendarSyncMetadata", type: .blob)
            try CustomerIntelligenceRemovalMigration.migrate(in: db)
            try WorkspaceNamingMigration.migrate(in: db)
            try addColumnIfNeeded(in: db, table: "jobs_search_index", column: "captionLanguage", type: .text)
            try addColumnIfNeeded(in: db, table: "dahlia_account_connections", column: "syncDiscoveryErrorJSON", type: .text)
        }

        migrator.registerMigration("v43_accountConnectionSyncDiscoveryError") { db in
            try addColumnIfNeeded(in: db, table: "dahlia_account_connections", column: "syncDiscoveryErrorJSON", type: .text)
        }

        migrator.registerMigration(
            "v44_workspaceAndTranscriptSchema",
            foreignKeyChecks: .deferred,
            merging: ["v44_workspaceSyncPullError"]
        ) { db, _ in
            try MeetingSyncMigration.repairEarlyWorkspaceSchema(in: db)
            try addColumnIfNeeded(in: db, table: "workspaces", column: "syncPullErrorJSON", type: .text)
            guard try db.tableExists("transcript_segments") else { return }
            try db.execute(sql: """
            DROP INDEX IF EXISTS transcript_segments_on_meetingId_startTime;
            CREATE INDEX IF NOT EXISTS transcript_segments_on_sessionId ON transcript_segments(sessionId);
            """)
        }

        migrator.registerMigration("v45_workspaceLiveTranscriptDraft") { db in
            try WorkspaceLiveTranscriptDraftMigration.migrate(in: db)
        }

        migrator.registerMigration("v46_workspacePersonalUser") { db in
            try addColumnIfNeeded(in: db, table: "workspaces", column: "personalUserId", type: .text)
        }

        migrator.registerMigration("v47_orphanedRecordingRecoveryState") { db in
            try OrphanedRecordingRecoveryRecord.createTableIfNeeded(in: db)
        }

        return migrator
    }()

    private static func recordingArchives(in db: Database) throws {
        try db.execute(sql: """
        CREATE TABLE recording_archives (
            sessionId TEXT PRIMARY KEY NOT NULL REFERENCES recording_sessions(id) ON DELETE CASCADE,
            meetingId TEXT NOT NULL REFERENCES meetings(id) ON DELETE CASCADE,
            vaultId TEXT NOT NULL REFERENCES vaults(id) ON DELETE CASCADE,
            connectionId TEXT,
            number INTEGER,
            audioJSON TEXT NOT NULL DEFAULT '{}',
            preparedJSON TEXT NOT NULL DEFAULT '{}',
            state TEXT NOT NULL DEFAULT 'pending',
            retryAt DATETIME,
            failureCode TEXT,
            verifiedAt DATETIME
        );
        CREATE INDEX recording_archives_meeting ON recording_archives(meetingId);
        """)
    }

    private static func vaultRelocation(in db: Database) throws {
        // Canonical relocation updates roots, children, and meetings in one transaction.
        // Ordinary project edits still require their original Vault in ProjectRecord.
        try db.execute(sql: """
        CREATE TABLE vault_relocation_scope (
            sourceVaultId BLOB NOT NULL, destinationVaultId BLOB NOT NULL,
            PRIMARY KEY(sourceVaultId, destinationVaultId)
        );
        DROP TRIGGER projects_prevent_vault_change;
        DROP TRIGGER IF EXISTS meetings_prevent_vault_change;
        CREATE TRIGGER projects_prevent_vault_change BEFORE UPDATE OF vaultId ON projects
        WHEN NEW.vaultId <> OLD.vaultId AND NOT EXISTS (
            SELECT 1 FROM vault_relocation_scope WHERE sourceVaultId = OLD.vaultId AND destinationVaultId = NEW.vaultId
        ) BEGIN SELECT RAISE(ABORT, 'project vault is immutable'); END;
        """)
        if try db.tableExists("meetings") {
            try db.execute(sql: """
            CREATE TRIGGER meetings_prevent_vault_change BEFORE UPDATE OF vaultId ON meetings
            WHEN NEW.vaultId <> OLD.vaultId AND NOT EXISTS (
                SELECT 1 FROM vault_relocation_scope WHERE sourceVaultId = OLD.vaultId AND destinationVaultId = NEW.vaultId
            ) BEGIN SELECT RAISE(ABORT, 'meeting vault is immutable'); END;
            """)
        }
        try addColumnIfNeeded(in: db, table: "recording_audio_files", column: "originalVaultPath", type: .text)
    }

    nonisolated static var migrationIdentifiers: [String] {
        migrator.migrations
    }

    nonisolated static var currentMigrationIdentifier: String {
        migrationIdentifiers.last ?? "unversioned"
    }

    nonisolated static var currentSchemaVersion: Int {
        schemaVersion(from: currentMigrationIdentifier) ?? 0
    }

    nonisolated static func schemaVersion(from migrationIdentifier: String) -> Int? {
        guard migrationIdentifier.first == "v" else { return nil }
        let digits = migrationIdentifier.dropFirst().prefix(while: \Character.isNumber)
        return Int(digits)
    }

    static func hasExpectedCurrentSchema(
        _ db: Database,
        excludingTableNames: Set<String> = []
    ) throws -> Bool {
        try hasExpectedSchema(db, upTo: currentMigrationIdentifier, excludingTableNames: excludingTableNames)
    }

    static func schemaMigrator(for identifier: String) -> DatabaseMigrator {
        (DocumentsAndSyncMigration.legacyIdentifiers.contains(identifier) || identifier == "v54_serverContentRetention") ? DevelopmentSchemaHistory
            .migrator(for: identifier) : migrator
    }

    static func hasExpectedSchema(
        _ db: Database,
        upTo migrationIdentifier: String,
        excludingTableNames: Set<String> = []
    ) throws -> Bool {
        let reference: any DatabaseWriter
        if migrationIdentifier == currentMigrationIdentifier {
            reference = try migratedInMemoryDatabase.get()
        } else {
            reference = try DatabaseQueue(configuration: configuration())
            try schemaMigrator(for: migrationIdentifier).migrate(reference, upTo: migrationIdentifier)
        }
        let expected = try reference.read {
            try schemaSignature(in: $0, excludingTableNames: excludingTableNames)
        }
        return try schemaSignature(in: db, excludingTableNames: excludingTableNames) == expected
    }

    private static func schemaSignature(
        in db: Database,
        excludingTableNames: Set<String>
    ) throws -> [String] {
        try Row.fetchAll(
            db,
            sql: """
            SELECT type, name, tbl_name, sql
            FROM sqlite_master
            WHERE sql IS NOT NULL
            ORDER BY type, name
            """
        ).map { row in
            let type: String = row["type"]
            let name: String = row["name"]
            let table: String = row["tbl_name"]
            let sql: String = row["sql"]
            return (type, name, table, sql)
        }.filter { object in
            !excludingTableNames.contains(object.1)
                && !excludingTableNames.contains(object.2)
        }.map { object in
            if object.0 == "table", object.1 == "transcript_segments" {
                return try transcriptSegmentsStructureSignature(in: db)
            }
            return "\(object.0)\u{0}\(object.1)\u{0}\(object.2)\u{0}\(object.3)"
        }
    }

    /// Released databases can have `translatedText` after `speakerLabel` because v6 added it
    /// in place. Column order is not semantically relevant, so compare this table structurally.
    private static func transcriptSegmentsStructureSignature(in db: Database) throws -> String {
        let columns = try Row.fetchAll(db, sql: "PRAGMA table_xinfo('transcript_segments')")
            .map { row -> String in
                let name: String = row["name"]
                let type: String = row["type"]
                let notNull: Int = row["notnull"]
                let defaultValue: String? = row["dflt_value"]
                let primaryKey: Int = row["pk"]
                let hidden: Int = row["hidden"]
                return [name, type, String(notNull), defaultValue ?? "", String(primaryKey), String(hidden)]
                    .joined(separator: "\u{0}")
            }
            .sorted()
        let foreignKeys = try Row.fetchAll(db, sql: "PRAGMA foreign_key_list('transcript_segments')")
            .map { row -> String in
                let referencedTable: String = row["table"]
                let from: String = row["from"]
                let to: String? = row["to"]
                let onUpdate: String = row["on_update"]
                let onDelete: String = row["on_delete"]
                let match: String = row["match"]
                return [referencedTable, from, to ?? "", onUpdate, onDelete, match]
                    .joined(separator: "\u{0}")
            }
            .sorted()
        return (["table", "transcript_segments"] + columns + foreignKeys).joined(separator: "\u{1}")
    }

    private static func addTranscriptPagingIndexIfNeeded(in db: Database) throws {
        guard try db.tableExists("transcript_segments") else { return }
        try db.execute(
            sql: """
            CREATE INDEX IF NOT EXISTS transcript_segments_on_meetingId_isConfirmed_startTime_id
            ON transcript_segments(meetingId, isConfirmed, startTime, id)
            """
        )
    }

    private static func addMeetingSidebarPagingIndexIfNeeded(in db: Database) throws {
        guard try db.tableExists("meetings") else { return }
        let columns = try Set(db.columns(in: "meetings").map(\.name))
        guard columns.isSuperset(of: ["vaultId", "createdAt", "id"]) else { return }
        try db.execute(
            sql: """
            CREATE INDEX IF NOT EXISTS meetings_on_vaultId_createdAt_id
            ON meetings(vaultId, createdAt, id)
            """
        )
    }

    private static func addMeetingRecordingStartedAt(in db: Database) throws {
        guard try db.tableExists("meetings") else { return }
        try addColumnIfNeeded(
            in: db,
            table: "meetings",
            column: "recordingStartedAt",
            type: .datetime
        )
        let meetingColumns = try Set(db.columns(in: "meetings").map(\.name))
        let hasRecordingEvidenceTables = try db.tableExists("recording_sessions")
            && db.tableExists("transcript_segments")
            && db.tableExists("recording_audio_segments")
        if hasRecordingEvidenceTables {
            try db.execute(
                sql: """
                UPDATE meetings
                SET recordingStartedAt = (
                    SELECT MIN(recording_sessions.startedAt)
                    FROM recording_sessions
                    WHERE recording_sessions.meetingId = meetings.id
                      AND \(RecordingSessionRecord.hasRecordingEvidenceSQL)
                )
                WHERE recordingStartedAt IS NULL
                """
            )
        }
        if meetingColumns.isSuperset(of: ["id", "vaultId", "recordingStartedAt", "createdAt"]) {
            try db.execute(
                sql: """
                CREATE INDEX IF NOT EXISTS meetings_on_vaultId_recordingStartedAt_createdAt_id
                ON meetings(vaultId, COALESCE(recordingStartedAt, createdAt), id)
                """
            )
        }
        if meetingColumns.isSuperset(of: ["id", "projectId", "recordingStartedAt", "createdAt"]) {
            try db.execute(
                sql: """
                CREATE INDEX IF NOT EXISTS meetings_on_projectId_recordingStartedAt_createdAt_id
                ON meetings(projectId, COALESCE(recordingStartedAt, createdAt), id)
                """
            )
        }
    }

    private static func addMeetingDescriptionColumnIfNeeded(in db: Database) throws {
        guard try db.tableExists("meetings") else { return }
        let columns = try String.fetchAll(db, sql: "SELECT name FROM pragma_table_info('meetings')")
        guard !columns.contains("description") else { return }
        try db.alter(table: "meetings") { table in
            table.add(column: "description", .text)
                .notNull()
                .defaults(to: "")
        }
    }

    // The segmented recording tables form one atomic schema migration.
    // swiftlint:disable:next function_body_length
    private static func addSegmentedRecordingAudioSchema(in db: Database) throws {
        // Some early development databases can legitimately contain only a subset of
        // the v3 schema. Keep those databases migratable without manufacturing parent
        // rows or weakening the foreign-key relationships of the segmented store.
        guard try db.tableExists("recording_sessions") else { return }

        try addColumnIfNeeded(
            in: db,
            table: "recording_sessions",
            column: "audioRetentionPolicy",
            type: .text
        )
        try addColumnIfNeeded(
            in: db,
            table: "recording_sessions",
            column: "retentionExpiresAt",
            type: .datetime
        )
        try addColumnIfNeeded(
            in: db,
            table: "recording_sessions",
            column: "batchFailureKind",
            type: .text
        )
        if try !db.tableExists("recording_audio_segments") {
            try db.create(table: "recording_audio_segments") { table in
                table.primaryKey("id", .blob)
                table.column("recordingSessionId", .blob).notNull()
                    .references("recording_sessions", onDelete: .cascade)
                table.column("source", .text).notNull()
                table.column("segmentIndex", .integer).notNull()
                table.column("generationId", .blob).notNull().unique()
                table.column("state", .text).notNull()
                table.column("partialRelativePath", .text).notNull().unique()
                table.column("finalRelativePath", .text).notNull().unique()
                table.column("sampleRate", .double).notNull()
                table.column("channelCount", .integer).notNull()
                table.column("sealedFrameCount", .integer)
                table.column("sessionStartOffsetSeconds", .double).notNull()
                table.column("sessionEndOffsetSeconds", .double)
                table.column("byteCount", .integer)
                table.column("sha256", .blob)
                table.column("finalizationStartedAt", .datetime)
                table.column("integrityVerifiedAt", .datetime)
                table.column("finalizedAt", .datetime)
                table.column("purgeRequestedAt", .datetime)
                table.column("purgedAt", .datetime)
                table.column("failureStage", .text)
                table.column("failureCode", .text)
                table.column("createdAt", .datetime).notNull()
                table.column("updatedAt", .datetime).notNull()
                table.uniqueKey(["recordingSessionId", "source", "segmentIndex"])
            }
            try db.create(
                index: "recording_audio_segments_on_session_state",
                on: "recording_audio_segments",
                columns: ["recordingSessionId", "state"]
            )
            try db.create(
                index: "recording_audio_segments_on_source_index",
                on: "recording_audio_segments",
                columns: ["recordingSessionId", "source", "segmentIndex"]
            )
        }

        if try !db.tableExists("recording_audio_segment_ranges") {
            try db.create(table: "recording_audio_segment_ranges") { table in
                table.primaryKey("id", .blob)
                table.column("audioSegmentId", .blob).notNull()
                    .references("recording_audio_segments", onDelete: .cascade)
                table.column("startFrame", .integer).notNull()
                table.column("frameCount", .integer)
                table.column("sessionOffsetSeconds", .double).notNull()
                table.column("localeIdentifier", .text).notNull()
                table.column("createdAt", .datetime).notNull()
                table.column("updatedAt", .datetime).notNull()
            }
            try db.create(
                index: "recording_audio_segment_ranges_on_segment_frame",
                on: "recording_audio_segment_ranges",
                columns: ["audioSegmentId", "startFrame"]
            )
        }

        if try !db.tableExists("recording_audio_source_progress") {
            try db.create(table: "recording_audio_source_progress") { table in
                table.column("recordingSessionId", .blob).notNull()
                    .references("recording_sessions", onDelete: .cascade)
                table.column("source", .text).notNull()
                table.column("isRequired", .boolean).notNull().defaults(to: false)
                table.column("captureState", .text).notNull()
                table.column("durableThroughOffsetSeconds", .double).notNull().defaults(to: 0)
                table.column("lastContiguousReadySegmentIndex", .integer)
                table.column("failureCode", .text)
                table.column("createdAt", .datetime).notNull()
                table.column("updatedAt", .datetime).notNull()
                table.primaryKey(["recordingSessionId", "source"])
            }
        }

        if try !db.tableExists("recording_audio_reconciliation_issues") {
            try db.create(table: "recording_audio_reconciliation_issues") { table in
                table.primaryKey("id", .blob)
                table.column("recordingSessionId", .blob)
                    .references("recording_sessions", onDelete: .cascade)
                table.column("audioSegmentId", .blob)
                    .references("recording_audio_segments", onDelete: .cascade)
                table.column("relativePath", .text)
                table.column("reason", .text).notNull()
                table.column("firstObservedAt", .datetime).notNull()
                table.column("lastObservedAt", .datetime).notNull()
                table.column("resolvedAt", .datetime)
            }
            try db.create(
                index: "recording_audio_reconciliation_issues_on_session",
                on: "recording_audio_reconciliation_issues",
                columns: ["recordingSessionId", "resolvedAt"]
            )
        }
    }

    private static func createSchema(in db: Database) throws {
        try createVaultsTable(in: db)
        try createProjectsTable(in: db)
        try createMeetingsTable(in: db)
        try createTranscriptSegmentsTable(in: db)
        try createTagsTable(in: db)
        try createMeetingTagsTable(in: db)
        try createNotesTable(in: db)
        try createScreenshotsTable(in: db)
        try createSummariesTable(in: db)
        // Legacy table kept in the v3 migration for existing database compatibility.
        // The app no longer reads or writes action item rows.
        try createActionItemsTable(in: db)
        try createCalendarEventsTable(in: db)
        try createInstructionsTable(in: db)
    }

    private static func createVaultsTable(in db: Database) throws {
        try db.create(table: "vaults") { t in
            t.primaryKey("id", .blob)
            t.column("path", .text).notNull().unique()
            t.column("name", .text).notNull()
            t.column("createdAt", .datetime).notNull()
            t.column("lastOpenedAt", .datetime).notNull()
        }
    }

    private static func createProjectsTable(in db: Database) throws {
        try db.create(table: "projects") { t in
            t.primaryKey("id", .blob)
            t.column("vaultId", .blob).notNull()
                .references("vaults", onDelete: .cascade)
            t.column("name", .text).notNull()
            t.column("createdAt", .datetime).notNull()
            // Kept for compatibility with databases migrated by v3. The app no longer reads or writes this value.
            t.column("googleDriveFolderId", .text)
            t.column("missingOnDisk", .boolean).notNull().defaults(to: false)
            t.uniqueKey(["vaultId", "name"])
        }
        try db.create(
            index: "projects_on_vaultId",
            on: "projects",
            columns: ["vaultId"]
        )
    }

    private static func createMeetingsTable(in db: Database) throws {
        try db.create(table: "meetings") { t in
            t.primaryKey("id", .blob)
            t.column("vaultId", .blob).notNull()
                .references("vaults", onDelete: .cascade)
            t.column("projectId", .blob)
                .references("projects", onDelete: .setNull)
            t.column("name", .text).notNull().defaults(to: "")
            t.column("status", .text).notNull().defaults(to: MeetingStatus.transcriptNotFound.rawValue)
            t.column("duration", .double)
            t.column("createdAt", .datetime).notNull()
            t.column("updatedAt", .datetime).notNull()
        }
        try db.create(
            index: "meetings_on_projectId",
            on: "meetings",
            columns: ["projectId"]
        )
        try db.create(
            index: "meetings_on_projectId_createdAt",
            on: "meetings",
            columns: ["projectId", "createdAt"]
        )
        try db.create(
            index: "meetings_on_vaultId_createdAt",
            on: "meetings",
            columns: ["vaultId", "createdAt"]
        )
    }

    private static func normalizeLegacyMeetingStatus(in db: Database) throws {
        guard try db.tableExists("meetings") else { return }
        try db.execute(
            sql: "UPDATE meetings SET status = ? WHERE status = ?",
            arguments: [MeetingStatus.ready.rawValue, "RECORDING"]
        )
    }

    private static func createTranscriptSegmentsTable(in db: Database) throws {
        try db.create(table: "transcript_segments") { t in
            t.primaryKey("id", .blob)
            t.column("meetingId", .blob).notNull()
                .references("meetings", onDelete: .cascade)
            t.column("startTime", .datetime).notNull()
            t.column("endTime", .datetime)
            t.column("text", .text).notNull()
            t.column("translatedText", .text)
            t.column("isConfirmed", .boolean).notNull().defaults(to: false)
            t.column("speakerLabel", .text)
        }
        try db.create(
            index: "transcript_segments_on_meetingId",
            on: "transcript_segments",
            columns: ["meetingId"]
        )
        try db.create(
            index: "transcript_segments_on_meetingId_startTime",
            on: "transcript_segments",
            columns: ["meetingId", "startTime"]
        )
    }

    private static func createTagsTable(in db: Database) throws {
        try db.create(table: "tags") { t in
            t.autoIncrementedPrimaryKey("id")
            t.column("name", .text).notNull().unique()
            t.column("colorHex", .text).notNull().defaults(to: "#808080")
            t.column("createdAt", .datetime).notNull()
        }
    }

    private static func createMeetingTagsTable(in db: Database) throws {
        try db.create(table: "meeting_tags") { t in
            t.column("meetingId", .blob).notNull()
                .references("meetings", onDelete: .cascade)
            t.column("tagId", .integer).notNull()
                .references("tags", onDelete: .cascade)
            t.primaryKey(["meetingId", "tagId"])
        }
        try db.create(
            index: "meeting_tags_on_tagId",
            on: "meeting_tags",
            columns: ["tagId"]
        )
    }

    private static func createNotesTable(in db: Database) throws {
        try db.create(table: "notes") { t in
            t.primaryKey("meetingId", .blob)
                .references("meetings", onDelete: .cascade)
            t.column("text", .text).notNull()
            t.column("createdAt", .datetime).notNull()
            t.column("updatedAt", .datetime).notNull()
        }
    }

    private static func createScreenshotsTable(in db: Database) throws {
        try db.create(table: "screenshots") { t in
            t.primaryKey("id", .blob)
            t.column("meetingId", .blob).notNull()
                .references("meetings", onDelete: .cascade)
            t.column("capturedAt", .datetime).notNull()
            t.column("imageData", .blob).notNull()
            t.column("mimeType", .text).notNull()
        }
        try db.create(
            index: "screenshots_on_meetingId",
            on: "screenshots",
            columns: ["meetingId"]
        )
    }

    private static func createSummariesTable(in db: Database) throws {
        try db.create(table: "summaries") { t in
            t.primaryKey("meetingId", .blob)
                .references("meetings", onDelete: .cascade)
            t.column("title", .text).notNull().defaults(to: "")
            t.column("summary", .text).notNull()
            t.column("googleFileId", .text)
            t.column("createdAt", .datetime).notNull()
        }
    }

    private static func createActionItemsTable(in db: Database) throws {
        try db.create(table: "action_items") { t in
            t.primaryKey("id", .blob)
            t.column("meetingId", .blob).notNull()
                .references("meetings", onDelete: .cascade)
            t.column("title", .text).notNull()
            t.column("assignee", .text).notNull().defaults(to: "")
            t.column("isCompleted", .boolean).notNull().defaults(to: false)
        }
        try db.create(
            index: "action_items_on_meetingId",
            on: "action_items",
            columns: ["meetingId"]
        )
    }

    private static func createCalendarEventsTable(in db: Database) throws {
        try db.create(table: "calendar_events") { t in
            t.autoIncrementedPrimaryKey("id")
            t.column("meetingId", .blob).notNull()
                .references("meetings", onDelete: .cascade)
                .unique()
            t.column("createdAt", .datetime).notNull()
            t.column("updatedAt", .datetime).notNull()
            t.column("platform", .text).notNull()
            t.column("platformId", .text).notNull()
            t.column("description", .text).notNull().defaults(to: "")
            t.column("icalUid", .text)
            t.column("start", .datetime).notNull()
            t.column("end", .datetime).notNull()
            t.column("meetingUrl", .text)
            t.uniqueKey(["platform", "platformId"])
        }
    }

    private static func createInstructionsTable(in db: Database) throws {
        try db.create(table: "instructions") { t in
            t.primaryKey("id", .blob)
            t.column("vaultId", .blob).notNull()
                .references("vaults", onDelete: .cascade)
            t.column("name", .text).notNull()
            t.column("content", .text).notNull()
            t.column("createdAt", .datetime).notNull()
            t.column("updatedAt", .datetime).notNull()
            t.uniqueKey(["vaultId", "name"])
        }
        try db.create(
            index: "instructions_on_vaultId_name",
            on: "instructions",
            columns: ["vaultId", "name"]
        )
    }

    private static func createInstructionsTableIfNeeded(in db: Database) throws {
        guard try !db.tableExists("instructions") else { return }
        try createInstructionsTable(in: db)
    }

    @discardableResult
    private static func addColumnIfNeeded(
        in db: Database,
        table tableName: String,
        column columnName: String,
        type columnType: Database.ColumnType
    ) throws -> Bool {
        guard try db.tableExists(tableName) else { return false }
        let columns = try String.fetchAll(db, sql: "SELECT name FROM pragma_table_info('\(tableName)')")
        guard !columns.contains(columnName) else { return false }
        try db.alter(table: tableName) { t in
            t.add(column: columnName, columnType)
        }
        return true
    }

    private static func addSummaryGoogleFileIdColumnIfNeeded(in db: Database) throws {
        guard try db.tableExists("summaries") else { return }

        let columns = try String.fetchAll(db, sql: "SELECT name FROM pragma_table_info('summaries')")

        if !columns.contains("googleFileId") {
            try db.alter(table: "summaries") { t in
                t.add(column: "googleFileId", .text)
            }
        }

        if columns.contains("googleDocumentId") {
            try db.execute(
                sql: """
                UPDATE summaries
                SET googleFileId = COALESCE(googleFileId, googleDocumentId)
                WHERE googleDocumentId IS NOT NULL
                """
            )
        }
    }

    private static func addTranscriptSegmentTranslatedTextColumnIfNeeded(in db: Database) throws {
        try addColumnIfNeeded(in: db, table: "transcript_segments", column: "translatedText", type: .text)
    }

    private static func addTranscriptAudioFeatureColumnsIfNeeded(in db: Database) throws {
        try addColumnIfNeeded(in: db, table: "transcript_segments", column: "audioFeatureVersion", type: .integer)
        try addColumnIfNeeded(in: db, table: "transcript_segments", column: "audioActiveRmsDecibels", type: .double)
        try addColumnIfNeeded(in: db, table: "transcript_segments", column: "audioMedianPitchHertz", type: .double)
        try addColumnIfNeeded(in: db, table: "transcript_segments", column: "audioVoicedFrameRatio", type: .double)
        try addColumnIfNeeded(in: db, table: "transcript_segments", column: "audioPitchSpreadHertz", type: .double)
    }

    private static func addRecordingSessionSchemaIfNeeded(in db: Database) throws {
        if try db.tableExists("meetings") {
            try createRecordingSessionsTableIfNeeded(in: db)
        }

        try addColumnIfNeeded(in: db, table: "transcript_segments", column: "sessionId", type: .blob)
        try addColumnIfNeeded(in: db, table: "screenshots", column: "sessionId", type: .blob)

        if try db.tableExists("meetings"),
           try db.tableExists("recording_sessions") {
            try backfillRecordingSessions(in: db)
        }
    }

    private static func addSummaryDocumentColumnIfNeeded(in db: Database) throws {
        try addColumnIfNeeded(in: db, table: "summaries", column: "document", type: .text)
    }

    private static func addSummaryVaultRelativePathColumnIfNeeded(in db: Database) throws {
        try addColumnIfNeeded(in: db, table: "summaries", column: "vaultRelativePath", type: .text)
    }

    private static func addProjectDescriptionColumnIfNeeded(in db: Database) throws {
        guard try db.tableExists("projects") else { return }
        let columns = try String.fetchAll(db, sql: "SELECT name FROM pragma_table_info('projects')")
        guard !columns.contains("description") || !columns.contains("legacyContextMigrated") else { return }

        try db.alter(table: "projects") { table in
            if !columns.contains("description") {
                table.add(column: "description", .text)
                    .notNull()
                    .defaults(to: "")
            }
            if !columns.contains("legacyContextMigrated") {
                table.add(column: "legacyContextMigrated", .boolean)
                    .notNull()
                    .defaults(to: false)
            }
        }
    }

    private static func replaceCalendarEventSchema(in db: Database) throws {
        if try db.tableExists("calendar_event_sources") {
            try db.drop(table: "calendar_event_sources")
        }
        if try db.tableExists("calendar_events") {
            // Calendar event rows are a cache. Meetings and all other user-authored data are retained.
            try db.drop(table: "calendar_events")
        }

        try createCanonicalCalendarEventTables(in: db)
        try addCalendarEventReferenceColumns(in: db)
    }

    private static func moveCalendarEventURLToCanonicalTable(in db: Database) throws {
        guard try db.tableExists("calendar_events") else { return }
        try addColumnIfNeeded(in: db, table: "calendar_events", column: "url", type: .text)

        guard try db.tableExists("calendar_event_sources") else { return }
        let sourceColumns = try String.fetchAll(
            db,
            sql: "SELECT name FROM pragma_table_info('calendar_event_sources')"
        )
        guard sourceColumns.contains("source_event_url") else { return }

        try db.execute(
            sql: """
            UPDATE calendar_events
            SET url = (
                SELECT source_event_url
                FROM calendar_event_sources
                WHERE calendar_event_sources.ical_uid = calendar_events.ical_uid
                  AND calendar_event_sources.recurrence_id = calendar_events.recurrence_id
                  AND source_event_url IS NOT NULL
                  AND trim(source_event_url) <> ''
                ORDER BY
                    CASE WHEN platform = ? THEN 0 ELSE 1 END,
                    updated_at DESC,
                    calendar_id,
                    platform_id
                LIMIT 1
            )
            WHERE url IS NULL
            """,
            arguments: [CalendarEventPlatform.googleCalendar]
        )
        try db.execute(sql: "ALTER TABLE calendar_event_sources DROP COLUMN source_event_url")
    }

    private static func strengthenCalendarEventIntegrity(in db: Database) throws {
        guard try db.tableExists("calendar_events") else { return }
        try normalizeLegacyDateRecurrenceIDs(in: db)

        guard try db.tableExists("meetings") else { return }
        try replaceCalendarEventMeetingIndex(in: db)
        try deleteUnreferencedCalendarEvents(in: db)
        try createCalendarEventCleanupTriggers(in: db)
    }

    private static func normalizeLegacyDateRecurrenceIDs(in db: Database) throws {
        try db.execute(
            sql: """
            INSERT OR IGNORE INTO calendar_events (
                ical_uid,
                recurrence_id,
                created_at,
                updated_at,
                title,
                description,
                start,
                "end",
                is_all_day,
                conference_uri,
                url
            )
            SELECT
                ical_uid,
                substr(recurrence_id, 12),
                created_at,
                updated_at,
                title,
                description,
                start,
                "end",
                is_all_day,
                conference_uri,
                url
            FROM calendar_events
            WHERE recurrence_id GLOB 'VALUE=DATE:[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]'
            """
        )
        if try db.tableExists("calendar_event_sources") {
            try db.execute(
                sql: """
                UPDATE calendar_event_sources
                SET recurrence_id = substr(recurrence_id, 12)
                WHERE recurrence_id GLOB 'VALUE=DATE:[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]'
                """
            )
        }
        if try db.tableExists("meetings") {
            try db.execute(
                sql: """
                UPDATE meetings
                SET calendar_event_recurrence_id = substr(calendar_event_recurrence_id, 12)
                WHERE calendar_event_recurrence_id
                    GLOB 'VALUE=DATE:[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]'
                """
            )
        }
        try db.execute(
            sql: """
            DELETE FROM calendar_events
            WHERE recurrence_id GLOB 'VALUE=DATE:[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]'
            """
        )
    }

    private static func replaceCalendarEventMeetingIndex(in db: Database) throws {
        try db.execute(sql: "DROP INDEX IF EXISTS meetings_on_calendar_event")
        try db.execute(
            sql: """
            CREATE INDEX meetings_on_calendar_event
            ON meetings (
                vaultId,
                calendar_event_ical_uid,
                calendar_event_recurrence_id,
                createdAt,
                id
            )
            """
        )
    }

    private static func deleteUnreferencedCalendarEvents(in db: Database) throws {
        try db.execute(
            sql: """
            DELETE FROM calendar_events
            WHERE NOT EXISTS (
                SELECT 1
                FROM meetings
                WHERE meetings.calendar_event_ical_uid = calendar_events.ical_uid
                  AND meetings.calendar_event_recurrence_id = calendar_events.recurrence_id
            )
            """
        )
    }

    private static func createCalendarEventCleanupTriggers(in db: Database) throws {
        try db.execute(
            sql: """
            CREATE TRIGGER meetings_calendar_event_cleanup_delete
            AFTER DELETE ON meetings
            WHEN OLD.calendar_event_ical_uid IS NOT NULL
            BEGIN
                DELETE FROM calendar_events
                WHERE ical_uid = OLD.calendar_event_ical_uid
                  AND recurrence_id = OLD.calendar_event_recurrence_id
                  AND NOT EXISTS (
                      SELECT 1
                      FROM meetings
                      WHERE calendar_event_ical_uid = OLD.calendar_event_ical_uid
                        AND calendar_event_recurrence_id = OLD.calendar_event_recurrence_id
                  );
            END
            """
        )
        try db.execute(
            sql: """
            CREATE TRIGGER meetings_calendar_event_cleanup_update
            AFTER UPDATE OF calendar_event_ical_uid, calendar_event_recurrence_id ON meetings
            WHEN OLD.calendar_event_ical_uid IS NOT NULL
              AND (
                  OLD.calendar_event_ical_uid IS NOT NEW.calendar_event_ical_uid
                  OR OLD.calendar_event_recurrence_id IS NOT NEW.calendar_event_recurrence_id
              )
            BEGIN
                DELETE FROM calendar_events
                WHERE ical_uid = OLD.calendar_event_ical_uid
                  AND recurrence_id = OLD.calendar_event_recurrence_id
                  AND NOT EXISTS (
                      SELECT 1
                      FROM meetings
                      WHERE calendar_event_ical_uid = OLD.calendar_event_ical_uid
                        AND calendar_event_recurrence_id = OLD.calendar_event_recurrence_id
                  );
            END
            """
        )
    }

    private static func createCanonicalCalendarEventTables(in db: Database) throws {
        try db.execute(
            sql: """
            CREATE TABLE calendar_events (
                ical_uid TEXT NOT NULL,
                recurrence_id TEXT NOT NULL DEFAULT '',
                created_at DATETIME NOT NULL,
                updated_at DATETIME NOT NULL,
                title TEXT NOT NULL DEFAULT '',
                description TEXT NOT NULL DEFAULT '',
                start DATETIME NOT NULL,
                "end" DATETIME NOT NULL,
                is_all_day BOOLEAN NOT NULL DEFAULT 0,
                conference_uri TEXT CHECK (conference_uri IS NULL OR trim(conference_uri) <> ''),
                PRIMARY KEY (ical_uid, recurrence_id)
            ) WITHOUT ROWID
            """
        )
        try db.execute(
            sql: """
            CREATE TABLE calendar_event_sources (
                platform TEXT NOT NULL,
                calendar_id TEXT NOT NULL,
                platform_id TEXT NOT NULL,
                ical_uid TEXT NOT NULL,
                recurrence_id TEXT NOT NULL,
                source_event_url TEXT,
                created_at DATETIME NOT NULL,
                updated_at DATETIME NOT NULL,
                PRIMARY KEY (platform, calendar_id, platform_id),
                FOREIGN KEY (ical_uid, recurrence_id)
                    REFERENCES calendar_events (ical_uid, recurrence_id)
                    ON UPDATE CASCADE
                    ON DELETE CASCADE
            ) WITHOUT ROWID
            """
        )
        try db.execute(
            sql: """
            CREATE INDEX calendar_event_sources_on_event
            ON calendar_event_sources (ical_uid, recurrence_id)
            """
        )
    }

    private static func addCalendarEventReferenceColumns(in db: Database) throws {
        guard try db.tableExists("meetings") else { return }
        try addColumnIfNeeded(
            in: db,
            table: "meetings",
            column: "calendar_event_ical_uid",
            type: .text
        )
        try addColumnIfNeeded(
            in: db,
            table: "meetings",
            column: "calendar_event_recurrence_id",
            type: .text
        )
        try db.execute(
            sql: """
            CREATE INDEX meetings_on_calendar_event
            ON meetings (calendar_event_ical_uid, calendar_event_recurrence_id, createdAt)
            """
        )
        // SQLite は ALTER TABLE で複合外部キーを追加できない。meetings を再作成せず
        // ユーザーデータを保持するため、同等の参照制約をトリガーで適用する。
        try createCalendarEventReferenceTriggers(in: db)
    }

    private static func createCalendarEventReferenceTriggers(in db: Database) throws {
        try createMeetingCalendarEventReferenceTriggers(in: db)
        try createCalendarEventMutationTriggers(in: db)
    }

    private static func createMeetingCalendarEventReferenceTriggers(in db: Database) throws {
        try db.execute(
            sql: """
            CREATE TRIGGER meetings_calendar_event_reference_insert
            BEFORE INSERT ON meetings
            WHEN
                (NEW.calendar_event_ical_uid IS NULL) <> (NEW.calendar_event_recurrence_id IS NULL)
                OR (
                    NEW.calendar_event_ical_uid IS NOT NULL
                    AND NOT EXISTS (
                        SELECT 1
                        FROM calendar_events
                        WHERE ical_uid = NEW.calendar_event_ical_uid
                          AND recurrence_id = NEW.calendar_event_recurrence_id
                    )
                )
            BEGIN
                SELECT RAISE(ABORT, 'invalid calendar event reference');
            END
            """
        )
        try db.execute(
            sql: """
            CREATE TRIGGER meetings_calendar_event_reference_update
            BEFORE UPDATE OF calendar_event_ical_uid, calendar_event_recurrence_id ON meetings
            WHEN
                (NEW.calendar_event_ical_uid IS NULL) <> (NEW.calendar_event_recurrence_id IS NULL)
                OR (
                    NEW.calendar_event_ical_uid IS NOT NULL
                    AND NOT EXISTS (
                        SELECT 1
                        FROM calendar_events
                        WHERE ical_uid = NEW.calendar_event_ical_uid
                          AND recurrence_id = NEW.calendar_event_recurrence_id
                    )
                )
            BEGIN
                SELECT RAISE(ABORT, 'invalid calendar event reference');
            END
            """
        )
    }

    private static func createCalendarEventMutationTriggers(in db: Database) throws {
        try db.execute(
            sql: """
            CREATE TRIGGER calendar_events_reference_delete
            BEFORE DELETE ON calendar_events
            WHEN EXISTS (
                SELECT 1
                FROM meetings
                WHERE calendar_event_ical_uid = OLD.ical_uid
                  AND calendar_event_recurrence_id = OLD.recurrence_id
            )
            BEGIN
                SELECT RAISE(ABORT, 'calendar event is referenced by a meeting');
            END
            """
        )
        try db.execute(
            sql: """
            CREATE TRIGGER calendar_events_reference_update
            AFTER UPDATE OF ical_uid, recurrence_id ON calendar_events
            BEGIN
                UPDATE meetings
                SET calendar_event_ical_uid = NEW.ical_uid,
                    calendar_event_recurrence_id = NEW.recurrence_id
                WHERE calendar_event_ical_uid = OLD.ical_uid
                  AND calendar_event_recurrence_id = OLD.recurrence_id;
            END
            """
        )
    }

    private static func addBatchTranscriptionSchemaIfNeeded(in db: Database) throws {
        guard try db.tableExists("recording_sessions") else { return }

        let columns = try String.fetchAll(db, sql: "SELECT name FROM pragma_table_info('recording_sessions')")
        let requiredColumns = [
            "transcriptionMode",
            "retainAudioAfterBatch",
            "batchCompletedAt",
            "batchLastError",
            "batchLastAttemptAt",
            "batchAttemptCount",
        ]
        if requiredColumns.contains(where: { !columns.contains($0) }) {
            try db.alter(table: "recording_sessions") { table in
                if !columns.contains("transcriptionMode") {
                    table.add(column: "transcriptionMode", .text)
                        .notNull()
                        .defaults(to: TranscriptionMode.realtime.rawValue)
                }
                if !columns.contains("retainAudioAfterBatch") {
                    table.add(column: "retainAudioAfterBatch", .boolean)
                        .notNull()
                        .defaults(to: false)
                }
                if !columns.contains("batchCompletedAt") {
                    table.add(column: "batchCompletedAt", .datetime)
                }
                if !columns.contains("batchLastError") {
                    table.add(column: "batchLastError", .text)
                }
                if !columns.contains("batchLastAttemptAt") {
                    table.add(column: "batchLastAttemptAt", .datetime)
                }
                if !columns.contains("batchAttemptCount") {
                    table.add(column: "batchAttemptCount", .integer)
                        .notNull()
                        .defaults(to: 0)
                }
            }
        }

        if try !db.tableExists("recording_audio_files") {
            try db.create(table: "recording_audio_files") { table in
                table.primaryKey("id", .blob)
                table.column("recordingSessionId", .blob).notNull()
                    .references("recording_sessions", onDelete: .cascade)
                table.column("source", .text).notNull()
                table.column("relativePath", .text).notNull()
                table.column("sampleRate", .double).notNull()
                table.column("channelCount", .integer).notNull()
                table.column("finalizedAt", .datetime)
                table.column("totalFrameCount", .integer)
                table.column("createdAt", .datetime).notNull()
                table.column("updatedAt", .datetime).notNull()
                table.uniqueKey(["recordingSessionId", "source"])
            }
            try db.create(
                index: "recording_audio_files_on_recordingSessionId",
                on: "recording_audio_files",
                columns: ["recordingSessionId"]
            )
        }

        if try !db.tableExists("recording_audio_ranges") {
            try db.create(table: "recording_audio_ranges") { table in
                table.primaryKey("id", .blob)
                table.column("audioFileId", .blob).notNull()
                    .references("recording_audio_files", onDelete: .cascade)
                table.column("startFrame", .integer).notNull()
                table.column("frameCount", .integer)
                table.column("sessionOffsetSeconds", .double).notNull()
                table.column("localeIdentifier", .text).notNull()
                table.column("createdAt", .datetime).notNull()
                table.column("updatedAt", .datetime).notNull()
            }
            try db.create(
                index: "recording_audio_ranges_on_audioFileId_startFrame",
                on: "recording_audio_ranges",
                columns: ["audioFileId", "startFrame"]
            )
        }
    }

    private static func addBatchAudioStorageLocationIfNeeded(in db: Database) throws {
        guard try db.tableExists("recording_audio_files") else { return }
        let columns = try String.fetchAll(db, sql: "SELECT name FROM pragma_table_info('recording_audio_files')")
        guard !columns.contains("storageLocation") else { return }

        // v10までのCAFはVaultへ直接保存していたため、既存行はvaultとして扱う。
        try db.alter(table: "recording_audio_files") { table in
            table.add(column: "storageLocation", .text)
                .notNull()
                .defaults(to: "vault")
        }
    }

    private static func addBatchDiscardedAtColumnIfNeeded(in db: Database) throws {
        try addColumnIfNeeded(
            in: db,
            table: "recording_sessions",
            column: "batchDiscardedAt",
            type: .datetime
        )
    }

    private static func addBatchLanguageOptionsIfNeeded(in db: Database) throws {
        guard try db.tableExists("recording_sessions") else { return }
        let columns = try String.fetchAll(db, sql: "SELECT name FROM pragma_table_info('recording_sessions')")
        if !columns.contains("batchLanguageDetectionMode") {
            try db.alter(table: "recording_sessions") { table in
                table.add(column: "batchLanguageDetectionMode", .text)
                    .notNull()
                    .defaults(to: BatchLanguageDetectionMode.manual.rawValue)
            }
        }
        if !columns.contains("batchSelectedLocaleIdentifier") {
            try db.alter(table: "recording_sessions") { table in
                table.add(column: "batchSelectedLocaleIdentifier", .text)
            }
        }
        if !columns.contains("batchAutomaticLanguageCandidatesJSON") {
            try db.alter(table: "recording_sessions") { table in
                table.add(column: "batchAutomaticLanguageCandidatesJSON", .text)
            }
        }
        guard try db.tableExists("recording_audio_segments"),
              try db.tableExists("recording_audio_segment_ranges") else { return }
        try db.execute(
            sql: """
            UPDATE recording_sessions
            SET batchSelectedLocaleIdentifier = (
                SELECT ranges.localeIdentifier
                FROM recording_audio_segment_ranges AS ranges
                JOIN recording_audio_segments AS segments ON segments.id = ranges.audioSegmentId
                WHERE segments.recordingSessionId = recording_sessions.id
                ORDER BY segments.segmentIndex, ranges.startFrame
                LIMIT 1
            )
            WHERE batchSelectedLocaleIdentifier IS NULL
            """
        )
    }

    private static func createRecordingSessionsTableIfNeeded(in db: Database) throws {
        guard try !db.tableExists("recording_sessions") else { return }
        try db.create(table: "recording_sessions") { t in
            t.primaryKey("id", .blob)
            t.column("meetingId", .blob).notNull()
                .references("meetings", onDelete: .cascade)
            t.column("startedAt", .datetime).notNull()
            t.column("endedAt", .datetime)
            t.column("duration", .double)
            t.column("offsetSeconds", .double).notNull().defaults(to: 0)
            t.column("createdAt", .datetime).notNull()
            t.column("updatedAt", .datetime).notNull()
        }
        try db.create(
            index: "recording_sessions_on_meetingId",
            on: "recording_sessions",
            columns: ["meetingId"]
        )
        try db.create(
            index: "recording_sessions_on_meetingId_startedAt",
            on: "recording_sessions",
            columns: ["meetingId", "startedAt"]
        )
    }

    private static func backfillRecordingSessions(in db: Database) throws {
        let hasTranscriptSegments = try db.tableExists("transcript_segments")
        let hasScreenshots = try db.tableExists("screenshots")

        let rows: [Row] = if hasTranscriptSegments {
            try Row.fetchAll(
                db,
                sql: """
                SELECT
                    meetings.id AS meetingId,
                    meetings.createdAt AS meetingCreatedAt,
                    meetings.duration AS meetingDuration,
                    MIN(transcript_segments.startTime) AS firstSegmentStartTime,
                    MAX(COALESCE(transcript_segments.endTime, transcript_segments.startTime)) AS lastSegmentEndTime
                FROM meetings
                LEFT JOIN transcript_segments ON transcript_segments.meetingId = meetings.id
                LEFT JOIN recording_sessions ON recording_sessions.meetingId = meetings.id
                WHERE recording_sessions.id IS NULL
                GROUP BY meetings.id
                """
            )
        } else {
            try Row.fetchAll(
                db,
                sql: """
                SELECT
                    meetings.id AS meetingId,
                    meetings.createdAt AS meetingCreatedAt,
                    meetings.duration AS meetingDuration,
                    NULL AS firstSegmentStartTime,
                    NULL AS lastSegmentEndTime
                FROM meetings
                LEFT JOIN recording_sessions ON recording_sessions.meetingId = meetings.id
                WHERE recording_sessions.id IS NULL
                GROUP BY meetings.id
                """
            )
        }

        for row in rows {
            let meetingId: UUID = row["meetingId"]
            let meetingCreatedAt: Date = row["meetingCreatedAt"]
            let meetingDuration: TimeInterval? = row["meetingDuration"]
            let firstSegmentStartTime: Date? = row["firstSegmentStartTime"]
            let lastSegmentEndTime: Date? = row["lastSegmentEndTime"]
            let startedAt = firstSegmentStartTime ?? meetingCreatedAt
            let transcriptDuration = lastSegmentEndTime.map { max(0, $0.timeIntervalSince(startedAt)) }
            let duration = transcriptDuration ?? meetingDuration
            let endedAt = lastSegmentEndTime
                ?? duration.map { startedAt.addingTimeInterval($0) }
            let sessionId = UUID.v7()

            try db.execute(
                sql: """
                INSERT INTO recording_sessions (
                    id, meetingId, startedAt, endedAt, duration, offsetSeconds, createdAt, updatedAt
                )
                VALUES (?, ?, ?, ?, ?, ?, ?, ?)
                """,
                arguments: [
                    sessionId,
                    meetingId,
                    startedAt,
                    endedAt,
                    duration,
                    0,
                    startedAt,
                    endedAt ?? startedAt,
                ]
            )

            if hasTranscriptSegments {
                try db.execute(
                    sql: """
                    UPDATE transcript_segments
                    SET sessionId = ?
                    WHERE meetingId = ? AND sessionId IS NULL
                    """,
                    arguments: [sessionId, meetingId]
                )
            }

            if hasScreenshots {
                try db.execute(
                    sql: """
                    UPDATE screenshots
                    SET sessionId = ?
                    WHERE meetingId = ? AND sessionId IS NULL
                    """,
                    arguments: [sessionId, meetingId]
                )
            }
        }
    }
}
