import DahliaAI
import DahliaStorage
#if canImport(Testing)
    import DahliaFoundation
    import Foundation
    import GRDB
    import Testing
    @testable import Dahlia
    @testable import DahliaDomain
    @testable import DahliaUI

    struct ReleaseSchemaMigrationTests {
        /// Migration identifiers shipped through v2.1.3 (v76), in registration order.
        /// Release preparation appends newly shipped identifiers. Never edit existing entries to make this pass:
        /// a mismatch means a shipped migration was renamed, reordered, or removed.
        private static let shippedMigrationIdentifiers = [
            "v3_googleDriveFolderSchema", "v4_instructionsSchema", "v5_summaryGoogleFileId", "v6_transcriptSegmentTranslation",
            "v7_normalizeLegacyMeetingStatus", "v8_recordingSessions", "v9_summaryDocument", "v10_batchTranscription",
            "v11_batchAudioStorageLocation", "v12_batchTranscriptionDiscard", "v13_summaryVaultRelativePath", "v14_projectDescription",
            "v15_calendarEventIdentity", "v16_calendarEventURL", "v17_calendarEventIntegrity", "v18_segmentedRecordingAudio",
            "v19_summaryExports", "v20_meetingDescription", "v21_removeLegacySummaryColumns", "v22_transcriptPagingIndex",
            "v23_batchLanguageOptions", "v24_projectWorkspaceHierarchy", "v25_customerIntelligence", "v26_meetingSidebarPagingIndex",
            "v27_customerIntelligenceWorkspace", "v28_customerIntelligenceTopicReferenceTimestamp", "v29_customerIntelligenceDirectCRUD",
            "v30_organizationDescription", "v31_meetingConversationMetrics", "v32_transcriptAudioFeatures", "v33_sharedOrganizationDomains",
            "v34_meetingRecordingStartedAt", "v35_searchDocuments", "v36_summarySearch", "v37_vectorSearch", "v38_screenshotOCRSearch",
            "v39_dahliaAccountConnections", "v40_vaultAIAccounts", "v41_vaultAISettingsBackfill", "v42_localFirstSchema",
            "v43_accountConnectionSyncDiscoveryError", "v44_workspaceAndTranscriptSchema", "v45_workspaceLiveTranscriptDraft",
            "v46_workspacePersonalUser", "v47_orphanedRecordingRecoveryState", "v54_documentsSyncAndBackgroundJobs",
            "v55_serverContentRetention",
            "v56_screenshotTextControlCharacters",
            "v57_accountsTable",
            "v58_searchDictionaries",
            "v59_chatHistory",
            "v60_meetingDisplayIndexes",
            "v61_summaryHistory",
            "v62_accountChatThreads",
            "v63_chatRuns",
            "v64_agentLearning",
            "v65_chatRunPresentation",
            "v66_skillCurator",
            "v67_providerAccounts",
            "v68_alwaysOnAgent",
            "v69_chatThreadSettled",
            "v70_schemaScaling",
            "v71_meetingCanvases",
            "v72_agentTaskSettlement",
            "v73_agentTimers",
            "v74_artifacts",
            "v75_screenshotCropRect",
            "v76_agentMeetingSources",
        ]

        @Test
        func shippedMigrationsKeepTheirIdentifiersAndOrder() {
            let registered = AppDatabaseManager.migrator.migrations.prefix(Self.shippedMigrationIdentifiers.count)
            #expect(Array(registered) == Self.shippedMigrationIdentifiers)
        }

        private func insertLegacyWorkspace(_ workspace: WorkspaceRecord, in db: Database) throws {
            try db.execute(
                sql: "INSERT INTO workspaces (id, name, createdAt, lastOpenedAt, generationSettings) VALUES (?, ?, ?, ?, ?)",
                arguments: [
                    workspace.id,
                    workspace.name,
                    workspace.createdAt,
                    workspace.lastOpenedAt,
                    String(decoding: JSONEncoder().encode(workspace.generationSettings), as: UTF8.self),
                ]
            )
        }

        @Test
        func personalWorkspaceMigrationPreservesRows() throws {
            let queue = try DatabaseQueue(configuration: AppDatabaseManager.configuration())
            try AppDatabaseManager.migrator.migrate(queue, upTo: "v45_workspaceLiveTranscriptDraft")
            let id = UUID.v7()
            try queue.write { db in
                try db.execute(
                    sql: "INSERT INTO workspaces (id, name, createdAt, lastOpenedAt) VALUES (?, 'Preserved', ?, ?)",
                    arguments: [id, Date.now, Date.now]
                )
            }
            try AppDatabaseManager.migrator.migrate(queue)
            try queue.read { db in
                let workspace = try #require(try WorkspaceRecord.fetchOne(db, key: id))
                #expect(workspace.name == "Preserved")
                #expect(try UUID.fetchOne(db, sql: "SELECT personalUserId FROM workspaces WHERE id = ?", arguments: [id]) == nil)
            }
        }

        @Test
        func workspaceAndTranscriptSchemaMigrationRepairsEarlyLocalFirstSchema() throws {
            let queue = try DatabaseQueue(configuration: AppDatabaseManager.configuration())
            try AppDatabaseManager.migrator.migrate(queue, upTo: "v43_accountConnectionSyncDiscoveryError")
            let existing = WorkspaceRecord(
                id: .v7(),
                path: nil,
                name: "Existing workspace",
                createdAt: .now,
                lastOpenedAt: .now
            )
            let meeting = MeetingRecord(
                id: .v7(),
                workspaceId: existing.id,
                name: "Existing meeting",
                createdAt: .now,
                updatedAt: .now
            )
            try queue.write { db in
                try insertLegacyWorkspace(existing, in: db)
                try meeting.insert(db)
                try db.execute(sql: "ALTER TABLE workspaces DROP COLUMN syncPullErrorJSON")
            }

            try AppDatabaseManager.migrator.migrate(queue, upTo: "v44_workspaceAndTranscriptSchema")

            try queue.write { db in
                #expect(try db.columns(in: "workspaces").contains { $0.name == "syncPullErrorJSON" })
                #expect(try WorkspaceRecord.fetchOne(db, key: existing.id)?.name == existing.name)
                #expect(try MeetingRecord.fetchOne(db, key: meeting.id)?.workspaceId == existing.id)
                #expect(try AppDatabaseManager.hasExpectedSchema(db, upTo: "v44_workspaceAndTranscriptSchema"))
                try insertLegacyWorkspace(WorkspaceRecord(
                    id: .v7(),
                    path: nil,
                    name: "New workspace",
                    createdAt: .now,
                    lastOpenedAt: .now
                ), in: db)
            }
        }

        @Test
        func renamedWorkspaceMigrationMergesPreviouslyAppliedIdentifier() throws {
            let queue = try DatabaseQueue(configuration: AppDatabaseManager.configuration())
            try AppDatabaseManager.migrator.migrate(queue, upTo: "v43_accountConnectionSyncDiscoveryError")
            try queue.write { db in
                try db.execute(sql: """
                INSERT INTO grdb_migrations (identifier)
                VALUES ('v44_workspaceSyncPullError'), ('v45_workspaceLiveTranscriptDraft')
                """)
                #expect(try AppDatabaseManager.migrator.hasBeenSuperseded(db))
            }

            try AppDatabaseManager.migrator.migrate(queue)

            try queue.read { db in
                let identifiers = try Set(String.fetchAll(db, sql: "SELECT identifier FROM grdb_migrations"))
                #expect(!identifiers.contains("v44_workspaceSyncPullError"))
                #expect(identifiers.contains("v44_workspaceAndTranscriptSchema"))
                #expect(try !AppDatabaseManager.migrator.hasBeenSuperseded(db))
                #expect(try db.indexes(on: "transcript_segments").contains { $0.name == "transcript_segments_on_sessionId" })
            }
        }

        @Test
        func workspaceSchemaRepairSkipsUnknownExtraColumn() throws {
            let queue = try DatabaseQueue(configuration: AppDatabaseManager.configuration())
            try AppDatabaseManager.migrator.migrate(queue, upTo: "v43_accountConnectionSyncDiscoveryError")
            let workspace = WorkspaceRecord(
                id: .v7(),
                path: nil,
                name: "Unknown schema workspace",
                createdAt: .now,
                lastOpenedAt: .now
            )
            try queue.write { db in
                try insertLegacyWorkspace(workspace, in: db)
                try db.execute(sql: "ALTER TABLE workspaces DROP COLUMN syncPullErrorJSON")
                try db.execute(sql: "ALTER TABLE workspaces ADD COLUMN unknownColumn TEXT")
                try db.execute(
                    sql: "UPDATE workspaces SET unknownColumn = 'preserved' WHERE id = ?",
                    arguments: [workspace.id]
                )
            }

            try AppDatabaseManager.migrator.migrate(queue, upTo: "v44_workspaceAndTranscriptSchema")

            try queue.read { db in
                let columns = try Set(db.columns(in: "workspaces").map(\.name))
                #expect(columns.contains("syncPullErrorJSON"))
                #expect(columns.contains("unknownColumn"))
                #expect(try String.fetchOne(
                    db,
                    sql: "SELECT unknownColumn FROM workspaces WHERE id = ?",
                    arguments: [workspace.id]
                ) == "preserved")
            }
        }

        @Test
        func liveTranscriptDraftMigrationPreservesEnabledPreferenceAndWorkspaceSettings() throws {
            let suite = "WorkspaceLiveTranscriptDraftMigration-\(UUID())"
            let defaults = try #require(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            defaults.set(true, forKey: "liveTranscriptDraftEnabled")
            let queue = try DatabaseQueue(configuration: AppDatabaseManager.configuration())
            try AppDatabaseManager.migrator.migrate(queue, upTo: "v44_workspaceAndTranscriptSchema")
            var workspace = WorkspaceRecord(
                id: .v7(),
                path: nil,
                name: "Existing workspace",
                createdAt: .now,
                lastOpenedAt: .now
            )
            workspace.generationSettings.local.model = "preserved-model"
            try queue.write { try insertLegacyWorkspace(workspace, in: $0) }

            try queue.write { try WorkspaceLiveTranscriptDraftMigration.migrate(in: $0, defaults: defaults) }

            try queue.read { db in
                let migrated = try #require(try WorkspaceRecord.fetchOne(db, key: workspace.id))
                #expect(migrated.generationSettings.liveTranscriptDraft)
                #expect(migrated.generationSettings.local.model == "preserved-model")
            }
        }

        @Test
        func transcriptSegmentIndexMigrationPreservesRowsAndUsesSessionIndex() throws {
            let queue = try DatabaseQueue(configuration: AppDatabaseManager.configuration())
            try AppDatabaseManager.migrator.migrate(queue, upTo: "v43_accountConnectionSyncDiscoveryError")
            let workspace = WorkspaceRecord(
                id: .v7(),
                path: nil,
                name: "Existing workspace",
                createdAt: .now,
                lastOpenedAt: .now
            )
            let meeting = MeetingRecord(
                id: .v7(),
                workspaceId: workspace.id,
                name: "Existing meeting",
                createdAt: .now,
                updatedAt: .now
            )
            let segment = TranscriptSegmentRecord(
                id: .v7(),
                meetingId: meeting.id,
                sessionId: .v7(),
                startTime: .now
            )
            try queue.write { db in
                try insertLegacyWorkspace(workspace, in: db)
                try meeting.insert(db)
                try segment.insert(db)
                #expect(try Int.fetchOne(
                    db,
                    sql: "SELECT count(*) FROM sqlite_master WHERE type = 'index' AND name = 'transcript_segments_on_meetingId_startTime'"
                ) == 1)
            }

            try AppDatabaseManager.migrator.migrate(queue, upTo: "v44_workspaceAndTranscriptSchema")

            try queue.read { db in
                #expect(try TranscriptSegmentRecord.fetchOne(db, key: segment.id)?.sessionId == segment.sessionId)
                #expect(try Int.fetchOne(
                    db,
                    sql: "SELECT count(*) FROM sqlite_master WHERE type = 'index' AND name = 'transcript_segments_on_meetingId_startTime'"
                ) == 0)
                let plan = try Row.fetchAll(
                    db,
                    sql: "EXPLAIN QUERY PLAN SELECT id FROM transcript_segments WHERE sessionId = ?",
                    arguments: [segment.sessionId]
                ).map { $0["detail"] as String }
                #expect(plan.contains { $0.contains("transcript_segments_on_sessionId") })
            }
        }

        @Test(arguments: [false, true])
        func releasedDataSurvivesAtomicUpgradeAndReopen(retryAfterFailure: Bool) throws {
            let queue = try DatabaseQueue(configuration: AppDatabaseManager.configuration())
            try AppDatabaseManager.migrator.migrate(queue, upTo: "v41_vaultAISettingsBackfill")
            let workspaceID = UUID.v7(), meetingID = UUID.v7(), segmentID = UUID.v7(), screenshotID = UUID.v7()
            let previewID = UUID.v7(), connectionID = UUID.v7()
            let sessionID = UUID.v7(), emptySessionID = UUID.v7(), completedSessionID = UUID.v7()
            let date = Date(timeIntervalSince1970: 1_780_000_000)
            let bytes = Data([1, 2, 3, 4])
            try queue.write { db in
                try db.execute(
                    sql: "INSERT INTO dahlia_account_connections(id, origin, clientID, createdAt) VALUES (?, ?, ?, ?)",
                    arguments: [connectionID, "https://example.com", "desktop", date]
                )
                try db.execute(sql: """
                INSERT INTO vaults(id, path, name, createdAt, lastOpenedAt, summaryModelID, aiSettingsBackfilled, accountConnectionId)
                VALUES (?, '/tmp/released-workspace', 'Released workspace', ?, ?, 'saved-model', 1, ?)
                """, arguments: [workspaceID, date, date, connectionID])
                try db.execute(
                    sql: "INSERT INTO meetings(id, vaultId, name, status, duration, createdAt, updatedAt) VALUES (?, ?, 'Released meeting', 'READY', 0, ?, ?)",
                    arguments: [meetingID, workspaceID, date, date]
                )
                for (id, start, end, duration) in [
                    (sessionID, date, nil as Date?, nil as Double?),
                    (emptySessionID, date.addingTimeInterval(10), nil, 2),
                    (completedSessionID, date.addingTimeInterval(20), date.addingTimeInterval(25), 5),
                ] {
                    try db.execute(sql: """
                    INSERT INTO recording_sessions(id, meetingId, startedAt, endedAt, duration, createdAt, updatedAt)
                    VALUES (?, ?, ?, ?, ?, ?, ?)
                    """, arguments: [id, meetingID, start, end, duration, start, end ?? start])
                }
                try db.execute(sql: """
                INSERT INTO transcript_segments(id, meetingId, sessionId, startTime, endTime, text, translatedText, isConfirmed, speakerLabel,
                    audioFeatureVersion, audioVoicedFrameRatio)
                VALUES (?, ?, ?, ?, ?, '原文', 'translation', 1, 'mic', 1, 0.7)
                """, arguments: [segmentID, meetingID, sessionID, date, date.addingTimeInterval(1)])
                try db.execute(sql: """
                INSERT INTO transcript_segments(id, meetingId, startTime, text, isConfirmed)
                VALUES (?, ?, ?, 'unfinished preview', 0)
                """, arguments: [previewID, meetingID, date])
                try db.execute(sql: """
                INSERT INTO summaries(meetingId, title, document, createdAt) VALUES (?, 'Saved summary', '{"version":1}', ?)
                """, arguments: [meetingID, date])
                try SummaryExportRecord.setURL("vault:///saved.md", meetingId: meetingID, type: .workspace, in: db)
                try MeetingNoteRecord(meetingId: meetingID, text: "user note", createdAt: date, updatedAt: date).insert(db)
                try db.execute(sql: """
                INSERT INTO screenshots(id, meetingId, capturedAt, imageData, mimeType, ocrText, caption)
                VALUES (?, ?, ?, ?, 'image/png', 'OCR 原文', 'caption')
                """, arguments: [screenshotID, meetingID, date, bytes])
                if retryAfterFailure {
                    // The final step must fail, after earlier steps have rebuilt tables and moved bodies.
                    try db.execute(sql: "CREATE TABLE workspace_relocation_scope(source_workspace_id BLOB, destination_workspace_id BLOB)")
                }
            }
            if retryAfterFailure {
                #expect(throws: DatabaseError.self) { try AppDatabaseManager.migrator.migrate(queue) }
                try queue.write { db in
                    #expect(try String
                        .fetchOne(db, sql: "SELECT identifier FROM grdb_migrations ORDER BY rowid DESC LIMIT 1") == "v41_vaultAISettingsBackfill")
                    #expect(try !db.tableExists("files"))
                    #expect(try String.fetchOne(db, sql: "SELECT text FROM transcript_segments") == "原文")
                    #expect(try Data.fetchOne(db, sql: "SELECT imageData FROM screenshots") == bytes)
                    #expect(try Date.fetchOne(db, sql: "SELECT endedAt FROM recording_sessions WHERE id = ?", arguments: [sessionID]) == nil)
                    try db.execute(sql: "DROP TABLE workspace_relocation_scope")
                }
            }
            try AppDatabaseManager.migrator.migrate(queue)
            let transcriptID = try queue.read { try TranscriptRecord.current(meetingID, in: $0)?.id }
            try AppDatabaseManager.migrator.migrate(queue)
            try queue.read { db in
                let workspace = try #require(try WorkspaceRecord.fetchOne(db, key: workspaceID))
                #expect(workspace.path == "/tmp/released-workspace" && workspace.summaryModelID == "saved-model")
                let sync = try #require(try Row.fetchOne(db, sql: """
                SELECT accountConnectionId, organizationId, syncRole, syncConfirmedConnectionId, syncPullErrorJSON
                FROM workspaces WHERE id = ?
                """, arguments: [workspaceID]))
                #expect(sync["accountConnectionId"] as UUID? == nil && sync["organizationId"] as UUID? == nil)
                #expect(sync["syncRole"] as String? == nil && sync["syncConfirmedConnectionId"] as UUID? == nil)
                let connection = try #require(try ProviderAccountRecord.fetchOne(db, key: connectionID))
                #expect(connection.kind == ProviderAccountRecord.dahliaKind)
                #expect(sync["syncPullErrorJSON"] as String? == nil)
                #expect(try Int.fetchOne(db, sql: "SELECT syncMutationGeneration FROM workspaces WHERE id = ?", arguments: [workspaceID]) == 0)
                #expect(try Int.fetchOne(db, sql: "SELECT syncMeetingEventsVersion FROM workspaces WHERE id = ?", arguments: [workspaceID]) == 0)
                let segment = try #require(try fetchTranscriptContent(id: segmentID, in: db))
                #expect(segment.text == "原文" && segment.translatedText == "translation")
                #expect(segment.audioSource == "mic" && segment.audioVoicedFrameRatio == 0.7)
                #expect(segment.startTime == date && segment.endTime == date.addingTimeInterval(1))
                #expect(segment.sessionId == sessionID)
                #expect(segment.createdAt == date.addingTimeInterval(25))
                let recovered = try #require(try RecordingSessionRecord.fetchOne(db, key: sessionID))
                #expect(recovered.endedAt == date.addingTimeInterval(1) && recovered.duration == 1)
                let empty = try #require(try RecordingSessionRecord.fetchOne(db, key: emptySessionID))
                #expect(empty.endedAt == date.addingTimeInterval(12) && empty.duration == 2)
                let completed = try #require(try RecordingSessionRecord.fetchOne(db, key: completedSessionID))
                #expect(completed.endedAt == date.addingTimeInterval(25) && completed.duration == 5)
                #expect(try RecordingSessionRecord.fetchCount(db) == 3)
                #expect(try MeetingRecord.fetchOne(db, key: meetingID)?.duration == 8)
                #expect(try Int.fetchOne(db, sql: "SELECT count(*) FROM transcript_segment_bodies WHERE segmentId = ?", arguments: [previewID]) == 0)
                #expect(try SummaryContent.fetchOne(db, key: meetingID)?.document == "{\"version\":1}")
                #expect(try SummaryExportRecord.fetchOne(meetingId: meetingID, type: .workspace, in: db)?.url == "vault:///saved.md")
                #expect(try MeetingNoteRecord.fetchOne(db, key: meetingID)?.text == "user note")
                let image = try #require(try MeetingScreenshotRecord.fetchOne(db, key: screenshotID))
                #expect(image.imageData == bytes && image.ocrText == "OCR 原文" && image.caption == "caption")
                #expect(try String.fetchOne(db, sql: "SELECT ocrText FROM file_text_bodies WHERE fileId = ?", arguments: [screenshotID]) == "OCR 原文")
                #expect(try String.fetchOne(
                    db,
                    sql: "SELECT json_extract(metadata, '$.ocr_text') FROM files WHERE id = ?",
                    arguments: [screenshotID]
                ) == nil)
                #expect(try TranscriptRecord.current(meetingID, in: db)?.id == transcriptID)
                #expect(try Int.fetchOne(db, sql: "SELECT count(*) FROM sync_operations") == 0)
                #expect(try Row.fetchAll(db, sql: "PRAGMA foreign_key_check").isEmpty)
                #expect(try String.fetchOne(db, sql: "PRAGMA integrity_check") == "ok")
                #expect(try AppDatabaseManager.hasExpectedCurrentSchema(db))
            }
        }

        @Test
        func migrationKeepsTranscriptionLocalAndPreservesEachWorkspaceModel() throws {
            let suite = "WorkspaceProcessingMigration-\(UUID())"
            let defaults = try #require(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            defaults.set("fr-FR", forKey: "transcriptionLocale")
            defaults.set("selected", forKey: "appLanguageScope")
            defaults.set("[\"fr\",\"en\"]", forKey: "enabledLanguageIdentifiers")
            defaults.set("en", forKey: "llmSummaryLanguage")
            defaults.set("low", forKey: "summaryDetailLevel")
            defaults.set(true, forKey: "liveTranscriptDraftEnabled")
            defaults.set(false, forKey: "automaticRecordingProcessingEnabled")
            let queue = try DatabaseQueue(configuration: AppDatabaseManager.configuration())
            try AppDatabaseManager.migrator.migrate(queue, upTo: "v41_vaultAISettingsBackfill")
            try queue.write { db in
                for model in ["first", "second"] {
                    try db.execute(sql: """
                    INSERT INTO vaults(id, path, name, createdAt, lastOpenedAt, summaryModelID, summaryReasoningEffort)
                    VALUES (?, ?, ?, ?, ?, ?, 'low')
                    """, arguments: [UUID.v7(), "/tmp/\(model)", model, Date.now, Date.now, model])
                }
                try MeetingSyncMigration.migrate(in: db, defaults: defaults)
                for row in try Row.fetchAll(db, sql: "SELECT name, generationSettings FROM vaults") {
                    let settings = try JSONDecoder().decode(WorkspaceGenerationSettings.self, from: Data((row["generationSettings"] as String).utf8))
                    #expect(settings.local.model == row["name"] as String)
                    #expect(settings.local.reasoningEffort == "low")
                    #expect(settings.outputLanguage == .en && settings.summary.style == .concise)
                    #expect(!settings.automaticProcessing)
                    let json = try #require(JSONSerialization.jsonObject(
                        with: Data((row["generationSettings"] as String).utf8)
                    ) as? [String: Any])
                    #expect(json["transcription"] == nil)
                }
                #expect(defaults.string(forKey: "transcriptionLocale") == "fr-FR")
                #expect(defaults.bool(forKey: "liveTranscriptDraftEnabled"))
                #expect(try !db.columns(in: "vaults").contains { $0.name == "summaryModelID" })
            }
        }

        @Test(arguments: ["v53_documentsSyncAndBackgroundJobs", "v54_serverContentRetention"])
        func v53DevelopmentDatabasePreservesPendingDocumentAndRecovery(prior: String) throws {
            let queue = try DatabaseQueue(configuration: AppDatabaseManager.configuration())
            try DevelopmentSchemaHistory.migrator(for: prior).migrate(queue)
            let workspaceID = UUID.v7(), documentID = UUID.v7(), recoveryID = UUID.v7()
            try queue.write { db in
                try WorkspaceRecord(id: workspaceID, path: nil, name: "Development", createdAt: .now, lastOpenedAt: .now).insertIntoLegacySchema(db)
                try db.execute(sql: """
                INSERT INTO documents(id, workspace_id, kind, checkpoint, createdAt, updatedAt)
                VALUES (?, ?, 'general', 'AAA=', ?, ?);
                INSERT INTO document_updates(documentId, payload, pending, createdAt) VALUES (?, 'AAA=', 1, ?);
                INSERT INTO document_recoveries(id, documentId, blocksJSON, reason, pending, createdAt)
                VALUES (?, ?, '[]', 'deleted', 1, ?);
                """, arguments: [documentID, workspaceID, Date(), Date(), documentID, Date(), recoveryID, documentID, Date()])
                #expect(try db.columns(in: "documents").first(where: { $0.name == "schemaVersion" })?.defaultValueSQL == "1")
                #expect(try AppDatabaseManager.hasExpectedSchema(db, upTo: prior))
            }
            try AppDatabaseManager.migrator.migrate(queue)
            try queue.read { db throws in
                #expect(try DocumentRecord.fetchOne(db, key: documentID)?.schemaVersion == 1)
                #expect(try DocumentUpdateRecord.filter(Column("documentId") == documentID).filter(Column("pending") == true).fetchCount(db) == 1)
                #expect(try DocumentRecoveryRecord.fetchOne(db, key: recoveryID)?.pending == true)
                #expect(try Row.fetchAll(db, sql: "PRAGMA foreign_key_check").isEmpty)
                #expect(try AppDatabaseManager.hasExpectedCurrentSchema(db))
            }
        }

        @Test
        func freshDatabaseRegistersConsolidatedMigration() throws {
            let database = try AppDatabaseManager(path: ":memory:")
            let identifiers = AppDatabaseManager.migrationIdentifiers
            let releaseIndex = try #require(identifiers.firstIndex(of: "v41_vaultAISettingsBackfill"))
            #expect(Array(identifiers.dropFirst(releaseIndex + 1)) == [
                "v42_localFirstSchema",
                "v43_accountConnectionSyncDiscoveryError",
                "v44_workspaceAndTranscriptSchema",
                "v45_workspaceLiveTranscriptDraft",
                "v46_workspacePersonalUser",
                "v47_orphanedRecordingRecoveryState",
                "v54_documentsSyncAndBackgroundJobs",
                "v55_serverContentRetention",
                "v56_screenshotTextControlCharacters",
                "v57_accountsTable",
                "v58_searchDictionaries",
                "v59_chatHistory",
                "v60_meetingDisplayIndexes",
                "v61_summaryHistory",
                "v62_accountChatThreads",
                "v63_chatRuns",
                "v64_agentLearning",
                "v65_chatRunPresentation",
                "v66_skillCurator",
                "v67_providerAccounts",
                "v68_alwaysOnAgent",
                "v69_chatThreadSettled",
                "v70_schemaScaling",
                "v71_meetingCanvases",
                "v72_agentTaskSettlement",
                "v73_agentTimers",
                "v74_artifacts",
                "v75_screenshotCropRect",
                "v76_agentMeetingSources",
            ])
            try database.dbQueue.read { db throws in
                #expect(try Row.fetchAll(db, sql: "PRAGMA foreign_key_check").isEmpty)
                #expect(try !db.columns(in: "workspaces").contains { $0.name == "appearance" })
                #expect(try !db.columns(in: "projects").contains { $0.name == "appearance" })
                #expect(try AppDatabaseManager.hasExpectedCurrentSchema(db))
            }
        }

        @Test(arguments: [false, true])
        func meetingSourceMigrationKeepsSourcesAndTheirEvents(existingColumn: Bool) throws {
            let queue = try DatabaseQueue(configuration: AppDatabaseManager.configuration())
            try AppDatabaseManager.migrator.migrate(queue, upTo: "v75_screenshotCropRect")
            let triggerSQL = "SELECT sql FROM sqlite_master WHERE type='trigger' ORDER BY name"
            let triggers = try queue.read { try String.fetchAll($0, sql: triggerSQL) }
            let agent = AgentRecord(
                id: UUID.v7().uuidString, name: "A", directory: "a", avatar: "mascot:E1", color: "#b3dbf4", createdAt: .now, updatedAt: .now
            )
            try queue.write { db in
                try agent.insert(db)
                for kind in ["mcp", "calendar"] {
                    let id = UUID.v7().uuidString
                    try AgentSourceRecord(
                        id: id, agentID: agent.id, name: kind, server: "", instructions: "", intervalMinutes: 15,
                        allowedSenders: "[]", cursor: "saved", enabled: false, createdAt: .now, updatedAt: .now, kind: kind
                    ).insert(db)
                    try db.execute(sql: """
                    INSERT INTO agent_event_inbox(id,agentID,sourceID,note,occurredAt,createdAt) VALUES(?,?,?,?,?,?)
                    """, arguments: [UUID.v7().uuidString, agent.id, id, kind, Date.now, Date.now])
                }
            }
            let sessionID = UUID.v7()
            if existingColumn {
                try AppDatabaseManager.migrator.migrate(queue, upTo: "v76_agentMeetingSources")
                try queue.write { db in
                    try db.execute(sql: "UPDATE agent_event_inbox SET batchSessionID=?", arguments: [sessionID])
                    try db.execute(sql: "DELETE FROM grdb_migrations WHERE identifier='v76_agentMeetingSources'")
                }
            }
            try AppDatabaseManager.migrator.migrate(queue)
            try queue.read { db in
                let retained = try Int.fetchOne(
                    db, sql: "SELECT count(*) FROM agent_event_inbox WHERE batchSessionID=?", arguments: [sessionID]
                )
                #expect(retained == (existingColumn ? 2 : 0))
                let kinds = try String.fetchAll(db, sql: """
                SELECT s.kind FROM agent_event_sources s JOIN agent_event_inbox e ON e.sourceID=s.id
                WHERE s.kind=e.note AND s.cursor='saved' AND s.enabled=0 AND s.agentID=? ORDER BY s.kind
                """, arguments: [agent.id])
                #expect(kinds == ["calendar", "mcp"])
                #expect(try String.fetchAll(db, sql: triggerSQL) == triggers)
                #expect(try Row.fetchAll(db, sql: "PRAGMA foreign_key_check").isEmpty)
                #expect(try AppDatabaseManager.hasExpectedCurrentSchema(db))
            }
        }

        @Test
        func screenshotCropRectMigrationPreservesExistingRowsAndProjectsCropRect() throws {
            let queue = try DatabaseQueue(configuration: AppDatabaseManager.configuration())
            try AppDatabaseManager.migrator.migrate(queue, upTo: "v74_artifacts")
            let workspaceID = UUID.v7()
            let meetingID = UUID.v7()
            let existingScreenshotID = UUID.v7()
            let newScreenshotID = UUID.v7()
            let now = Date.now
            let existingReference = try ScreenshotRemoteReference(
                origin: "",
                accountConnectionId: nil,
                fileId: existingScreenshotID,
                contentHash: String(repeating: "a", count: 64)
            ).jsonString()
            try queue.write { db in
                try WorkspaceRecord(id: workspaceID, path: nil, name: "W", createdAt: now, lastOpenedAt: now).insert(db)
                try MeetingRecord(id: meetingID, workspaceId: workspaceID, name: "M", createdAt: now, updatedAt: now).insert(db)
                try MeetingScreenshotRecord(
                    id: existingScreenshotID,
                    meetingId: meetingID,
                    capturedAt: now,
                    mimeType: "image/webp",
                    contentHash: String(repeating: "a", count: 64),
                    contentLength: 42,
                    pixelWidth: 200,
                    pixelHeight: 100,
                    localReference: existingReference
                ).insert(db)
            }

            try AppDatabaseManager.migrator.migrate(queue)

            let cropRect = try #require(ScreenshotCropRect(x: 0.1, y: 0.2, width: 0.7, height: 0.6))
            let newReference = try ScreenshotRemoteReference(
                origin: "",
                accountConnectionId: nil,
                fileId: newScreenshotID,
                contentHash: String(repeating: "b", count: 64)
            ).jsonString()
            try queue.write { db in
                try MeetingScreenshotRecord(
                    id: newScreenshotID,
                    meetingId: meetingID,
                    capturedAt: now.addingTimeInterval(1),
                    mimeType: "image/webp",
                    contentHash: String(repeating: "b", count: 64),
                    contentLength: 84,
                    pixelWidth: 400,
                    pixelHeight: 200,
                    cropRect: cropRect,
                    localReference: newReference
                ).insert(db)
            }

            try queue.read { db in
                let existing = try #require(try MeetingScreenshotRecord.fetchOne(db, key: existingScreenshotID))
                #expect(existing.cropRect == nil)
                #expect(existing.pixelWidth == 200 && existing.pixelHeight == 100)
                let inserted = try #require(try MeetingScreenshotRecord.fetchOne(db, key: newScreenshotID))
                #expect(inserted.cropRect == cropRect)
                #expect(inserted.pixelWidth == 400 && inserted.pixelHeight == 200)
            }
        }

        @Test
        func accountsMigrationKeepsConnectionsAndRewritesEveryReference() throws {
            let queue = try DatabaseQueue(configuration: AppDatabaseManager.configuration())
            try AppDatabaseManager.migrator.migrate(queue, upTo: "v56_screenshotTextControlCharacters")
            let id = UUID.v7()
            let connectionID = UUID.v7()
            try queue.write { db in
                try db.execute(
                    sql: "INSERT INTO dahlia_account_connections (id, origin, clientID, createdAt) VALUES (?, 'https://server.example.com', 'desktop', ?)",
                    arguments: [connectionID, Date.now]
                )
                try db.execute(
                    sql: "INSERT INTO workspaces (id, name, createdAt, lastOpenedAt, chatModelID) VALUES (?, 'Preserved', ?, ?, 'model')",
                    arguments: [id, Date.now, Date.now]
                )
            }

            try AppDatabaseManager.migrator.migrate(queue)

            try queue.write { db in
                let workspace = try #require(try WorkspaceRecord.fetchOne(db, key: id))
                #expect(workspace.name == "Preserved" && workspace.chatModelID == "model")
                #expect(try UUID.fetchOne(db, sql: "SELECT accountConnectionId FROM workspaces WHERE id = ?", arguments: [id]) == nil)
                #expect(try UUID.fetchOne(db, sql: "SELECT databricksConnectionId FROM workspaces WHERE id = ?", arguments: [id]) == nil)
                let connection = try #require(try ProviderAccountRecord.fetchOne(db, key: connectionID))
                #expect(connection.origin == "https://server.example.com" && connection.kind == ProviderAccountRecord.dahliaKind)
                try Self.expectNoReferenceToTheConnectionsTable(in: db)
                // Inserting a workspace checks its foreign keys, which failed while they named the old table.
                let databricks = ProviderAccountRecord(
                    DatabricksConnection(id: .v7(), host: "https://dbc-1.cloud.databricks.com"), createdAt: .now
                )
                try databricks.insert(db)
                try db.execute(
                    sql: "INSERT INTO workspaces (id, name, createdAt, lastOpenedAt, databricksConnectionId) VALUES (?, 'New', ?, ?, ?)",
                    arguments: [UUID.v7(), Date.now, Date.now, databricks.id]
                )
                #expect(try AppDatabaseManager.hasExpectedCurrentSchema(db))
            }
        }

        @Test
        func developmentDatabaseFromTheFirstAccountsMigrationIsRepaired() throws {
            let queue = try DatabaseQueue(configuration: AppDatabaseManager.configuration())
            try AppDatabaseManager.migrator.migrate(queue, upTo: "v56_screenshotTextControlCharacters")
            // The first `v57_accounts` renamed the table with the legacy behavior and foreign keys off, as GRDB runs
            // migrations, leaving references to the old name. Foreign keys only turn off outside a transaction.
            try queue.writeWithoutTransaction { db in
                try db.execute(sql: """
                PRAGMA foreign_keys = OFF;
                PRAGMA legacy_alter_table = ON;
                ALTER TABLE dahlia_account_connections RENAME TO accounts;
                ALTER TABLE accounts DROP COLUMN syncDiscoveryErrorJSON;
                ALTER TABLE accounts ADD COLUMN kind TEXT NOT NULL DEFAULT 'dahlia';
                ALTER TABLE accounts ADD COLUMN email TEXT;
                ALTER TABLE accounts ADD COLUMN workspaceID TEXT;
                ALTER TABLE workspaces ADD COLUMN databricksConnectionId BLOB REFERENCES accounts(id) ON DELETE SET NULL;
                PRAGMA legacy_alter_table = OFF;
                PRAGMA foreign_keys = ON;
                INSERT INTO grdb_migrations (identifier) VALUES ('v57_accounts');
                """)
                #expect(try String.fetchAll(db, sql: "SELECT name FROM sqlite_master WHERE sql LIKE '%dahlia_account_connections%'")
                    .contains("workspaces"))
            }

            try AppDatabaseManager.migrator.migrate(queue)

            try queue.write { db in
                try Self.expectNoReferenceToTheConnectionsTable(in: db)
                try WorkspaceRecord(id: .v7(), path: nil, name: "New", createdAt: .now, lastOpenedAt: .now).insert(db)
                #expect(try AppDatabaseManager.hasExpectedCurrentSchema(db))
            }
        }

        @Test
        func alwaysOnMigrationPreservesThreadsAndUsesAgentSettingsDefaults() throws {
            let queue = try DatabaseQueue(configuration: AppDatabaseManager.configuration())
            try AppDatabaseManager.migrator.migrate(queue, upTo: "v67_providerAccounts")
            let id = UUID.v7().uuidString
            try queue.write { db in
                try db.execute(
                    sql: "INSERT INTO chat_threads (id, accountID, title, status, createdAt, updatedAt) VALUES (?, 'local', 'Kept', 'idle', ?, ?)",
                    arguments: [id, Date.now, Date.now]
                )
            }

            try AppDatabaseManager.migrator.migrate(queue)

            try queue.write { db in
                let thread = try #require(try ChatThreadRecord.fetchOne(db, key: id))
                #expect(thread.title == "Kept" && thread.agentID == nil)
                // Omit settingsJSON to exercise the schema default and the typed settings defaults.
                try db.execute(sql: """
                INSERT INTO agents (id, name, directory, avatar, color, threadID, createdAt, updatedAt)
                VALUES ('agent', 'Agent', 'agent', 'mascot:E1', '#000000', ?, ?, ?)
                """, arguments: [id, Date.now, Date.now])
                let agent = try #require(try AgentRecord.fetchOne(db, key: "agent"))
                #expect(agent.settings.smartRouting && agent.settings.workerApprovalMethod == .autoReview && agent.threadID == id)
                #expect(agent.settings.workerDeniedTools.isEmpty)
                #expect(try Row.fetchAll(db, sql: "PRAGMA foreign_key_check").isEmpty)
                #expect(try AppDatabaseManager.hasExpectedCurrentSchema(db))
            }
        }

        @Test func taskSettlementMigrationPreservesHistoricalFinishedTasks() throws {
            let queue = try DatabaseQueue(configuration: AppDatabaseManager.configuration())
            try AppDatabaseManager.migrator.migrate(queue, upTo: "v71_meetingCanvases")
            let threadID = UUID.v7().uuidString
            let taskID = UUID.v7().uuidString
            let runID = UUID.v7()
            try queue.write { db in
                let agent = try AgentRecord.insertForTest(in: db)
                try ChatThreadRecord(id: threadID, accountID: "local", title: "Kept", createdAt: .now, updatedAt: .now).insert(db)
                try db.execute(sql: """
                INSERT INTO agent_tasks (id, agentID, title, instructions, threadID, status, createdAt, updatedAt)
                VALUES (?, ?, 'Finished', 'Keep instructions', ?, 'done', ?, ?)
                """, arguments: [taskID, agent.id, threadID, Date.now, Date.now])
                try db.execute(sql: """
                INSERT INTO chat_runs (id, threadID, rootRunID, status, input, effort, approvalMethod, createdAt)
                VALUES (?, ?, ?, 'queued', 'Pending', 'medium', 'ask', ?)
                """, arguments: [runID, threadID, runID, Date.now])
            }
            try AppDatabaseManager.migrator.migrate(queue)
            try ChatThreadStore(dbQueue: queue).interruptQueuedRun(runID)
            try queue.read { db in
                let task = try #require(try AgentTaskRecord.fetchOne(db, key: taskID))
                #expect(task.status == "done" && task.instructions == "Keep instructions" && task.settleRequestedAt == nil && task
                    .settleRequestID == nil)
                #expect(try ChatThreadRecord.fetchOne(db, key: threadID)?.settledAt == nil)
                #expect(try Int64.fetchOne(db, sql: "SELECT revision FROM chat_settled_state WHERE id=1") == 0)
                #expect(try ChatRunRecord.fetchOne(db, key: runID)?.recoverySteerFinishID == nil)
                #expect(try Row.fetchAll(db, sql: "PRAGMA foreign_key_check").isEmpty)
                #expect(try AppDatabaseManager.hasExpectedCurrentSchema(db))
            }
        }

        @Test
        func settledMigrationKeepsThreadsActive() throws {
            let queue = try DatabaseQueue(configuration: AppDatabaseManager.configuration())
            try AppDatabaseManager.migrator.migrate(queue, upTo: "v68_alwaysOnAgent")
            let id = UUID.v7().uuidString
            try queue.write { db in
                try db.execute(
                    sql: "INSERT INTO chat_threads (id, accountID, title, status, createdAt, updatedAt) VALUES (?, 'local', 'Kept', 'idle', ?, ?)",
                    arguments: [id, Date.now, Date.now]
                )
            }

            try AppDatabaseManager.migrator.migrate(queue)

            try queue.read { db in
                let thread = try #require(try ChatThreadRecord.fetchOne(db, key: id))
                #expect(thread.title == "Kept" && thread.settledAt == nil)
                #expect(try AppDatabaseManager.hasExpectedCurrentSchema(db))
            }
        }

        @Test
        func schemaScalingMigrationKeepsRowsAndStartsReviewsFromTheBeginning() throws {
            let queue = try DatabaseQueue(configuration: AppDatabaseManager.configuration())
            try AppDatabaseManager.migrator.migrate(queue, upTo: "v69_chatThreadSettled")
            let thread = UUID.v7().uuidString
            let review = UUID.v7().uuidString
            try queue.write { db in
                try db.execute(sql: """
                INSERT INTO chat_threads (id, accountID, title, status, createdAt, updatedAt, memoryTurns) VALUES (?, 'local', 'Kept', 'idle', ?, ?, 4);
                INSERT INTO chat_items (id, threadID, seq, data, createdAt) VALUES (?, ?, 0, '{"type":"message","role":"user","content":"hi"}', ?);
                INSERT INTO agent_reviews (id, accountID, threadID, kind, snapshot, effort, status, createdAt)
                VALUES (?, 'local', ?, 'memory', 'saved', 'medium', 'pending', ?);
                """, arguments: [thread, Date.now, Date.now, UUID.v7(), thread, Date.now, review, thread, Date.now])
            }
            let tables = ["chat_threads", "chat_items", "agent_reviews", "jobs_background"]
            let before = try queue.read { db in try tables.map { try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM \($0)") } }

            try AppDatabaseManager.migrator.migrate(queue)

            try queue.read { db in
                #expect(try tables.map { try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM \($0)") } == before)
                let row = try #require(try Row.fetchOne(
                    db, sql: "SELECT memoryTurns, memoryReviewedSeq, skillReviewedSeq FROM chat_threads WHERE id = ?", arguments: [thread]
                ))
                #expect(row["memoryTurns"] as Int == 4 && row["memoryReviewedSeq"] as Int64 == -1 && row["skillReviewedSeq"] as Int64 == -1)
                let saved = try #require(try AgentReviewRecord.fetchOne(db, key: review))
                #expect(saved.snapshot == "saved" && saved.throughSeq == nil)
                #expect(try Row.fetchAll(db, sql: "PRAGMA foreign_key_check").isEmpty)
                #expect(try AppDatabaseManager.hasExpectedCurrentSchema(db))
            }
        }

        @Test
        func providerAccountsMigrationKeepsConnectionsAndTheirReferences() throws {
            let queue = try DatabaseQueue(configuration: AppDatabaseManager.configuration())
            try AppDatabaseManager.migrator.migrate(queue, upTo: "v66_skillCurator")
            let databricks = ProviderAccountRecord(
                DatabricksConnection(id: .v7(), host: "https://dbc-1.cloud.databricks.com", email: "me@example.com"),
                createdAt: .now
            )
            let workspaceID = UUID.v7()
            try queue.write { db in
                try db.execute(
                    sql: "INSERT INTO accounts (id, origin, clientID, createdAt, kind, email) VALUES (?, ?, ?, ?, ?, ?)",
                    arguments: [databricks.id, databricks.origin, databricks.clientID, databricks.createdAt, databricks.kind, databricks.email]
                )
                try db.execute(
                    sql: "INSERT INTO workspaces (id, name, createdAt, lastOpenedAt, databricksConnectionId) VALUES (?, 'Preserved', ?, ?, ?)",
                    arguments: [workspaceID, Date.now, Date.now, databricks.id]
                )
            }

            try AppDatabaseManager.migrator.migrate(queue)

            try queue.write { db in
                #expect(try !db.tableExists("accounts"))
                let connection = try #require(try ProviderAccountRecord.fetchOne(db, key: databricks.id))
                #expect(connection.origin == databricks.origin && connection.kind == ProviderAccountRecord.databricksKind)
                #expect(connection.email == "me@example.com" && connection.name == nil)
                #expect(try UUID
                    .fetchOne(db, sql: "SELECT databricksConnectionId FROM workspaces WHERE id = ?", arguments: [workspaceID]) == databricks.id)
                // Every foreign key names the renamed table, so the reference still holds and still clears on delete.
                #expect(try String.fetchAll(db, sql: #"SELECT name FROM sqlite_master WHERE sql LIKE '%REFERENCES "accounts"%'"#).isEmpty)
                #expect(try Row.fetchAll(db, sql: "PRAGMA foreign_key_check").isEmpty)
                var named = connection
                named.name = "Work"
                try named.update(db)
                #expect(try ProviderAccountRecord.fetchOne(db, key: databricks.id)?.name == "Work")
                _ = try ProviderAccountRecord.deleteOne(db, key: databricks.id)
                #expect(try UUID.fetchOne(db, sql: "SELECT databricksConnectionId FROM workspaces WHERE id = ?", arguments: [workspaceID]) == nil)
                #expect(try AppDatabaseManager.hasExpectedCurrentSchema(db))
            }
        }

        private static func expectNoReferenceToTheConnectionsTable(in db: Database) throws {
            #expect(try String.fetchAll(db, sql: "SELECT name FROM sqlite_master WHERE sql LIKE '%dahlia_account_connections%'").isEmpty)
        }

        @Test
        func screenshotTextMigrationCleansOnlyLocalAccountControlCharacters() throws {
            let queue = try DatabaseQueue(configuration: AppDatabaseManager.configuration())
            try AppDatabaseManager.migrator.migrate(queue, upTo: "v55_serverContentRetention")
            let connection = ProviderAccountRecord(
                id: .v7(), origin: "https://server.example.com", clientID: "desktop", createdAt: .now,
                kind: "dahlia"
            )
            let local = WorkspaceRecord(id: .v7(), path: nil, name: "Local", createdAt: .now, lastOpenedAt: .now)
            let server = WorkspaceRecord(id: .v7(), path: nil, name: "Server", createdAt: .now, lastOpenedAt: .now)
            let localMeeting = MeetingRecord(
                id: .v7(), workspaceId: local.id, projectId: nil, name: "Local", description: "", createdAt: .now, updatedAt: .now
            )
            let serverMeeting = MeetingRecord(
                id: .v7(), workspaceId: server.id, projectId: nil, name: "Server", description: "", createdAt: .now, updatedAt: .now
            )
            func screenshot(in meeting: MeetingRecord, ocrText: String, caption: String) -> MeetingScreenshotRecord {
                MeetingScreenshotRecord(
                    id: .v7(), meetingId: meeting.id, sessionId: nil, capturedAt: .now, imageData: nil, mimeType: "image/webp",
                    ocrText: ocrText, caption: caption, contentHash: "hash", contentLength: 1, localReference: "local"
                )
            }
            let degenerate = "Maps\n\u{07}\n\u{1B}[0m\n\u{1B}[0m"
            let localShot = screenshot(in: localMeeting, ocrText: degenerate, caption: "A \u{13}browser")
            let serverShot = screenshot(in: serverMeeting, ocrText: degenerate, caption: "A \u{13}browser")
            let dirtyCaptionShot = screenshot(in: localMeeting, ocrText: "  Keep\n\tlayout  ", caption: "Clean\u{07}")
            try queue.write { db in
                // Before `v57_accountsTable`, accounts were `dahlia_account_connections`.
                try db.execute(
                    sql: "INSERT INTO dahlia_account_connections (id, origin, clientID, createdAt) VALUES (?, ?, ?, ?)",
                    arguments: [connection.id, connection.origin, connection.clientID, connection.createdAt]
                )
                try local.insertIntoLegacySchema(db)
                try server.insertIntoLegacySchema(db)
                try db.execute(
                    sql: "UPDATE workspaces SET accountConnectionId = ?, organizationId = ?, syncRole = 'admin' WHERE id = ?",
                    arguments: [connection.id, UUID.v7(), server.id]
                )
                try localMeeting.insert(db)
                try serverMeeting.insert(db)
                for shot in [localShot, serverShot, dirtyCaptionShot] {
                    try shot.insert(db)
                }
                try db.execute(sql: "DELETE FROM jobs_background")
            }

            try AppDatabaseManager.migrator.migrate(queue)

            try queue.read { db throws in
                let text = { (id: UUID) in
                    try Row.fetchOne(db, sql: "SELECT ocrText, caption FROM file_text_bodies WHERE fileId = ?", arguments: [id])
                }
                let cleaned = try #require(try text(localShot.id))
                #expect(cleaned["ocrText"] as String? == "Maps")
                #expect(cleaned["caption"] as String? == "A browser")
                let untouched = try #require(try text(serverShot.id))
                #expect(untouched["ocrText"] as String? == degenerate)
                #expect(untouched["caption"] as String? == "A \u{13}browser")
                let captionOnly = try #require(try text(dirtyCaptionShot.id))
                #expect(captionOnly["ocrText"] as String? == "  Keep\n\tlayout  ")
                #expect(captionOnly["caption"] as String? == "Clean")
                let reindexed = try UUID.fetchAll(db, sql: "SELECT targetKey FROM jobs_background WHERE targetKind = 'screenshot'")
                #expect(Set(reindexed) == [localShot.id, dirtyCaptionShot.id])
            }
        }

        @Test
        func previouslyAppliedV42GetsAccountConnectionSyncDiscoveryErrorColumn() throws {
            // v43 re-adds the column; `v57_accountsTable` later drops it with the rest of the discovery cache.
            let queue = try DatabaseQueue(configuration: AppDatabaseManager.configuration())
            try AppDatabaseManager.migrator.migrate(queue, upTo: "v42_localFirstSchema")
            let connectionID = UUID.v7()
            try queue.write { db in
                try db.execute(sql: "ALTER TABLE dahlia_account_connections DROP COLUMN syncDiscoveryErrorJSON")
                try db.execute(
                    sql: "INSERT INTO dahlia_account_connections(id, origin, clientID, createdAt) VALUES (?, ?, ?, ?)",
                    arguments: [connectionID, "https://example.com", "desktop", Date.now]
                )
            }

            try AppDatabaseManager.migrator.migrate(queue, upTo: "v43_accountConnectionSyncDiscoveryError")

            try queue.read { db throws in
                #expect(try db.columns(in: "dahlia_account_connections").contains { $0.name == "syncDiscoveryErrorJSON" })
                #expect(try String.fetchOne(db, sql: "SELECT origin FROM dahlia_account_connections WHERE id = ?", arguments: [connectionID])
                    == "https://example.com")
            }
        }

        @Test
        func customerIntelligenceRemovalKeepsMeetingsAndCalendarEvents() throws {
            let queue = try DatabaseQueue(configuration: AppDatabaseManager.configuration())
            try AppDatabaseManager.migrator.migrate(queue, upTo: "v41_vaultAISettingsBackfill")
            let workspaceID = UUID.v7()
            let meetingID = UUID.v7()
            let now = Date(timeIntervalSince1970: 1_789_000_000)
            try queue.write { db in
                try db.execute(
                    sql: "INSERT INTO vaults(id, path, name, createdAt, lastOpenedAt) VALUES (?, '/tmp/migration', 'Migration', ?, ?)",
                    arguments: [workspaceID, now, now]
                )
                try db.execute(sql: """
                INSERT INTO calendar_events (
                    ical_uid, recurrence_id, created_at, updated_at, title, description,
                    start, "end", is_all_day
                ) VALUES ('migration@example.invalid', '', ?, ?, 'Event', '', ?, ?, 0)
                """, arguments: [now, now, now, now.addingTimeInterval(3600)])
                try db.execute(
                    sql: """
                    INSERT INTO meetings(id, vaultId, name, status, duration, createdAt, updatedAt, calendar_event_ical_uid,
                    calendar_event_recurrence_id) VALUES (?, ?, 'Meeting', 'READY', 0, ?, ?, 'migration@example.invalid', '')
                    """,
                    arguments: [meetingID, workspaceID, now, now]
                )
                try db.execute(sql: """
                INSERT INTO contacts (id, vaultId, displayName, revision, createdAt, updatedAt)
                VALUES (?, ?, 'Removed', 1, ?, ?)
                """, arguments: [UUID.v7(), workspaceID, now, now])
            }

            try AppDatabaseManager.migrator.migrate(queue)

            try queue.read { db in
                for table in CustomerIntelligenceRemovalMigration.removedTables {
                    #expect(try !db.tableExists(table))
                }
                #expect(try !db.tableExists("glossary_terms"))
                #expect(try !db.tableExists("glossary_term_references"))
                #expect(try MeetingRecord.fetchOne(db, key: meetingID)?.name == "Meeting")
                let event = try #require(try CalendarEventRecord.fetchOne(
                    db,
                    key: ["ical_uid": "migration@example.invalid", "recurrence_id": ""]
                ))
                #expect(event.attendees.isEmpty)
            }
        }
    }
#endif
