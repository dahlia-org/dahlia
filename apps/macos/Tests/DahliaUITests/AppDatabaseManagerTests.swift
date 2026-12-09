import DahliaFoundation
import DahliaRecordingWorkflow
import DahliaStorage
import Foundation
import GRDB
import os
@testable import Dahlia
@testable import DahliaDomain
@testable import DahliaUI

#if canImport(Testing)
    import Testing

    struct EmptyFileDatabaseTests {
        @Test(arguments: [false, true])
        func fileInitializationPreservesDataAndMigrationCallbacks(usesPool: Bool) throws {
            let directory = FileManager.default.temporaryDirectory.appending(path: "dahlia-empty-database-\(UUID.v7())")
            defer { try? FileManager.default.removeItem(at: directory) }
            let path = directory.appending(path: "database.sqlite").path
            let database = try AppDatabaseManager(path: path, usesDatabasePool: usesPool)
            try database.dbQueue.read { db throws in
                #expect(try AppDatabaseManager.hasExpectedCurrentSchema(db))
                #expect(try AppDatabaseManager.migrator.hasCompletedMigrations(db))
                #expect(try Row.fetchAll(db, sql: "PRAGMA foreign_key_check").isEmpty)
            }
            let workspace = WorkspaceRecord(id: .v7(), path: nil, name: "Preserved", createdAt: .now, lastOpenedAt: .now)
            try database.dbQueue.write { db in try workspace.insert(db) }
            let saved = try database.dbQueue.read { db in try WorkspaceRecord.fetchOne(db, key: workspace.id) }
            try database.close()
            let withoutCallback = try AppDatabaseManager(path: path, usesDatabasePool: usesPool)
            #expect(try withoutCallback.dbQueue.read { db in try WorkspaceRecord.fetchOne(db, key: workspace.id) } == saved)
            try withoutCallback.close()
            let calls = OSAllocatedUnfairLock(initialState: 0)
            let reopened = try AppDatabaseManager(path: path, usesDatabasePool: usesPool, onMigration: { calls.withLock { $0 += 1 } })
            #expect(calls.withLock { $0 } == 0)
            #expect(try reopened.dbQueue.read { db in try WorkspaceRecord.fetchOne(db, key: workspace.id) } == saved)
            try reopened.close()
            let freshPath = directory.appending(path: "with-callback.sqlite").path
            let migrated = try AppDatabaseManager(path: freshPath, usesDatabasePool: usesPool, onMigration: { calls.withLock { $0 += 1 } })
            #expect(calls.withLock { $0 } == 1)
            #expect(try migrated.dbQueue.read { db in try AppDatabaseManager.hasExpectedCurrentSchema(db) })
            try migrated.close()
        }
    }

    struct MigratedFileDatabaseTests {
        @Test(arguments: [false, true])
        func migratedFileMatchesTheMigrationPathAndRefusesAnExistingFile(usesPool: Bool) throws {
            let directory = FileManager.default.temporaryDirectory.appending(path: "dahlia-migrated-file-\(UUID.v7())")
            defer { try? FileManager.default.removeItem(at: directory) }
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let path = directory.appending(path: "database.sqlite").path
            let database = try AppDatabaseManager.migratedFile(path: path, usesDatabasePool: usesPool)
            try database.dbQueue.read { db throws in
                #expect(try AppDatabaseManager.hasExpectedCurrentSchema(db))
                #expect(try AppDatabaseManager.migrator.hasCompletedMigrations(db))
                #expect(try Row.fetchAll(db, sql: "PRAGMA foreign_key_check").isEmpty)
            }
            #expect(try FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? Int == 0o600)
            let workspace = WorkspaceRecord(id: .v7(), path: nil, name: "Preserved", createdAt: .now, lastOpenedAt: .now)
            try database.dbQueue.write { db in try workspace.insert(db) }
            try database.close()
            #expect(throws: CocoaError.self) { try AppDatabaseManager.migratedFile(path: path, usesDatabasePool: usesPool) }
            let reopened = try AppDatabaseManager(path: path, usesDatabasePool: usesPool)
            #expect(try reopened.dbQueue.read { db in try WorkspaceRecord.fetchOne(db, key: workspace.id) } != nil)
            try reopened.close()
        }
    }

    @MainActor
    // Migration coverage is intentionally kept in one suite so schema versions remain easy to audit together.
    // swiftlint:disable:next type_body_length
    struct AppDatabaseManagerTests {
        @Test
        func workspaceImportDestinationMigrationPreservesV48Data() throws {
            let queue = try DatabaseQueue()
            try DevelopmentSchemaHistory.migrator.migrate(queue, upTo: "v48_independentDocuments")
            let connection = ProviderAccountRecord(
                id: .v7(),
                origin: "https://migration.example.com",
                clientID: "test",
                createdAt: .now,
                kind: "dahlia"
            )
            let workspace = WorkspaceRecord(id: .v7(), path: nil, name: "Local", createdAt: .now, lastOpenedAt: .now)
            let meeting = MeetingRecord(id: .v7(), workspaceId: workspace.id, name: "Preserved", createdAt: .now, updatedAt: .now)
            try queue.write { db in
                // Before `v57_accountsTable`, accounts were `dahlia_account_connections`.
                try db.execute(
                    sql: "INSERT INTO dahlia_account_connections (id, origin, clientID, createdAt) VALUES (?, ?, ?, ?)",
                    arguments: [connection.id, connection.origin, connection.clientID, connection.createdAt]
                )
                try workspace.insertIntoLegacySchema(db)
                try meeting.insert(db)
            }
            let before = try queue.read { db in
                try (WorkspaceRecord.fetchOne(db, key: workspace.id), MeetingRecord.fetchOne(db, key: meeting.id))
            }
            try AppDatabaseManager.migrator.migrate(queue)
            try queue.read { db throws in
                #expect(try WorkspaceRecord.fetchOne(db, key: workspace.id) == before.0)
                #expect(try MeetingRecord.fetchOne(db, key: meeting.id) == before.1)
                #expect(try Row.fetchAll(db, sql: "PRAGMA foreign_key_check").isEmpty)
            }
        }

        @Test
        func collectionAppearanceMigrationPreservesExistingRows() throws {
            let queue = try DatabaseQueue()
            try AppDatabaseManager.migrator.migrate(queue, upTo: "v41_vaultAISettingsBackfill")
            let workspaceID = UUID.v7()
            try queue.write { db in
                try db.execute(
                    sql: "INSERT INTO vaults (id, path, name, createdAt, lastOpenedAt) VALUES (?, '/tmp/preserved', ?, ?, ?)",
                    arguments: [workspaceID, "Preserved", Date.now, Date.now]
                )
            }
            try AppDatabaseManager.migrator.migrate(queue)
            try queue.read { db in
                let workspace = try #require(try WorkspaceRecord.fetchOne(db, key: workspaceID))
                #expect(workspace.name == "Preserved")
                #expect(workspace.appearance == nil)
                #expect(try db.columns(in: "projects").contains { $0.name == "icon" })
            }
        }

        @Test
        func databaseFileUsesPrivatePermissions() throws {
            let databaseURL = FileManager.default.temporaryDirectory
                .appending(path: "dahlia-database-permissions-\(UUID.v7().uuidString)")
                .appendingPathExtension("sqlite")
            defer { try? FileManager.default.removeItem(at: databaseURL) }

            _ = try AppDatabaseManager(path: databaseURL.path)
            let attributes = try FileManager.default.attributesOfItem(atPath: databaseURL.path)
            let permissions = try #require(attributes[.posixPermissions] as? NSNumber)
            #expect(permissions.intValue == 0o600)
        }

        @Test
        func fileDatabaseUsesAWALConnectionPool() throws {
            let databaseURL = FileManager.default.temporaryDirectory
                .appending(path: "dahlia-database-search-reader-\(UUID.v7().uuidString)")
                .appendingPathExtension("sqlite")
            defer { try? FileManager.default.removeItem(at: databaseURL) }

            let manager = try AppDatabaseManager(path: databaseURL.path, usesDatabasePool: true)
            let writerMode = try manager.dbQueue.write { try String.fetchOne($0, sql: "PRAGMA journal_mode") }
            let readerMode = try manager.dbQueue.read { try String.fetchOne($0, sql: "PRAGMA journal_mode") }

            #expect(manager.dbQueue.writer is DatabasePool)
            #expect(writerMode?.lowercased() == "wal")
            #expect(readerMode?.lowercased() == "wal")
        }

        @Test
        func walContentionFallsBackToThePrimaryConnection() async throws {
            let databaseDirectory = FileManager.default.temporaryDirectory
                .appending(path: "dahlia-database-wal-contention-\(UUID.v7().uuidString)")
            let databaseURL = databaseDirectory.appending(path: "dahlia.sqlite")
            defer { try? FileManager.default.removeItem(at: databaseDirectory) }

            let lockingManager = try AppDatabaseManager(path: databaseURL.path)
            // The fallback waits out the busy timeout; keep that wait off the shared main actor.
            try await Task.detached {
                try lockingManager.dbQueue.read { db in
                    _ = try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM meetings")
                    let fallbackManager = try AppDatabaseManager(
                        path: databaseURL.path,
                        usesDatabasePool: true
                    )
                    #expect(fallbackManager.dbQueue.writer is DatabaseQueue)
                }
            }.value
        }

        @Test
        func searchReadTransactionDoesNotBlockDurableWrites() async throws {
            let databaseDirectory = FileManager.default.temporaryDirectory
                .appending(path: "dahlia-database-search-concurrency-\(UUID.v7().uuidString)")
            let databaseURL = databaseDirectory.appending(path: "dahlia.sqlite")
            defer { try? FileManager.default.removeItem(at: databaseDirectory) }

            let manager = try AppDatabaseManager(path: databaseURL.path, usesDatabasePool: true)
            let readStarted = OSAllocatedUnfairLock(initialState: false)
            let releaseRead = DispatchSemaphore(value: 0)
            let writeFinished = OSAllocatedUnfairLock(initialState: false)
            let readTask = Task.detached {
                try manager.dbQueue.read { db in
                    _ = try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM meetings")
                    readStarted.withLock { $0 = true }
                    releaseRead.wait()
                }
            }
            #expect(await pollUntil { readStarted.withLock { $0 } })

            let writeTask = Task.detached {
                try manager.dbQueue.write { db in
                    try db.execute(
                        sql: "UPDATE search_index_state SET updatedAt = updatedAt WHERE indexKind = 'fts'"
                    )
                }
                writeFinished.withLock { $0 = true }
            }
            let completedWhileReading = await pollUntil(timeout: .seconds(1)) { writeFinished.withLock { $0 } }
            releaseRead.signal()
            try await readTask.value
            try await writeTask.value

            #expect(completedWhileReading)
        }

        @Test
        func inMemoryDatabasesUseCurrentSchemaAndRemainIndependent() throws {
            let database = try AppDatabaseManager(path: ":memory:")
            let isolatedDatabase = try AppDatabaseManager(path: ":memory:")
            let inspectedTables = [
                "projects",
                "summaries",
                "summary_bodies",
                "transcript_segments",
                "recording_sessions",
                "meeting_attachments",
                "recording_audio_files",
                "instructions",
            ]
            let schema = try database.dbQueue.read { db in
                let columns = try Dictionary(uniqueKeysWithValues: inspectedTables.map { table in
                    try (table, db.columns(in: table).map(\.name))
                })
                let tables = try Set(String.fetchAll(
                    db,
                    sql: "SELECT name FROM sqlite_master WHERE type = 'table'"
                ))
                let instructionUniqueIndexCount = try Int.fetchOne(
                    db,
                    sql: """
                    SELECT COUNT(*)
                    FROM (
                        SELECT il.name
                        FROM pragma_index_list('instructions') AS il
                        JOIN pragma_index_info(il.name) AS ii
                        WHERE il."unique" = 1
                        GROUP BY il.name
                        HAVING group_concat(ii.name, ',') = 'workspace_id,name'
                    )
                    """
                )
                return (columns, tables, instructionUniqueIndexCount)
            }

            #expect(schema.0["projects"] == [
                "id", "workspace_id", "parentProjectId", "name", "nameKey",
                "createdAt", "description", "projectType", "revision", "legacyAppearanceMigrated", "icon", "color",
            ])
            #expect(schema.0["summaries"] == ["meetingId", "title", "createdAt"])
            #expect(schema.0["summary_bodies"]?.contains("document") == true)
            #expect(schema.0["transcript_segments"]?.contains("translatedText") == true)
            #expect(schema.0["transcript_segments"]?.contains("sessionId") == true)
            #expect(schema.0["recording_sessions"]?.contains("transcriptionMode") == true)
            #expect(schema.0["recording_sessions"]?.contains("retainAudioAfterBatch") == true)
            #expect(schema.0["recording_sessions"]?.contains("batchCompletedAt") == true)
            #expect(schema.0["recording_sessions"]?.contains("batchLastError") == true)
            #expect(schema.0["recording_sessions"]?.contains("batchLastAttemptAt") == true)
            #expect(schema.0["recording_sessions"]?.contains("batchAttemptCount") == true)
            #expect(schema.0["recording_sessions"]?.contains("batchDiscardedAt") == true)
            #expect(schema.0["recording_sessions"]?.contains("batchLanguageDetectionMode") == true)
            #expect(schema.0["recording_sessions"]?.contains("batchSelectedLocaleIdentifier") == true)
            #expect(schema.0["recording_sessions"]?.contains("batchAutomaticLanguageCandidatesJSON") == true)
            #expect(schema.0["recording_sessions"]?.contains("audioRetentionPolicy") == true)
            #expect(schema.0["recording_sessions"]?.contains("retentionExpiresAt") == true)
            #expect(schema.0["recording_sessions"]?.contains("batchFailureKind") == true)
            #expect(schema.0["meeting_attachments"]?.contains("sessionId") == true)
            #expect(schema.0["recording_audio_files"]?.contains("storageLocation") == true)
            #expect(Set(schema.0["instructions"] ?? []).isSuperset(of: ["workspace_id", "name", "content"]))
            #expect(schema.1.isSuperset(of: [
                "recording_sessions",
                "recording_audio_ranges",
                "recording_audio_segments",
                "recording_audio_segment_ranges",
                "recording_audio_source_progress",
                "recording_audio_reconciliation_issues",
            ]))
            #expect(schema.2 == 1)

            try database.dbQueue.write { db in
                try db.create(table: "fixture_isolation") { table in
                    table.column("id", .integer)
                }
            }
            let leaked = try isolatedDatabase.dbQueue.read { db in
                try db.tableExists("fixture_isolation")
            }
            #expect(!leaked)
            let laterDatabase = try AppDatabaseManager(path: ":memory:")
            let inherited = try laterDatabase.dbQueue.read { db in
                try db.tableExists("fixture_isolation")
            }
            #expect(!inherited)
        }

        @Test
        func meetingSidebarPagingMigrationAddsIndexWithoutChangingRows() throws {
            let databaseURL = FileManager.default.temporaryDirectory
                .appending(path: "dahlia-sidebar-index-\(UUID.v7())")
                .appendingPathExtension("sqlite")
            defer { try? FileManager.default.removeItem(at: databaseURL) }

            let queue = try DatabaseQueue(path: databaseURL.path)
            try AppDatabaseManager.migrator.migrate(queue, upTo: "v25_customerIntelligence")
            let workspace = WorkspaceRecord(
                id: .v7(),
                path: "/tmp/sidebar-index-workspace",
                name: "Workspace",
                createdAt: .now,
                lastOpenedAt: .now
            )
            let meeting = MeetingRecord(
                id: .v7(),
                workspaceId: workspace.id,
                projectId: nil,
                name: "Preserved",
                createdAt: .now,
                updatedAt: .now
            )
            try queue.write { db in
                try insertLegacyWorkspace(workspace, in: db)
                try db.execute(
                    sql: "INSERT INTO meetings (id, vaultId, name, createdAt, updatedAt) VALUES (?, ?, ?, ?, ?)",
                    arguments: [meeting.id, meeting.workspaceId, meeting.name, meeting.createdAt, meeting.updatedAt]
                )
            }

            let migrated = try AppDatabaseManager(path: databaseURL.path)
            let result = try migrated.dbQueue.read { db in
                let columns = try String.fetchAll(
                    db,
                    sql: """
                    SELECT name
                    FROM pragma_index_info('meetings_on_workspace_id_createdAt_id')
                    ORDER BY seqno
                    """
                )
                let preserved = try MeetingRecord.fetchOne(db, key: meeting.id)
                return (columns, preserved)
            }

            #expect(result.0 == ["workspace_id", "createdAt", "id"])
            #expect(result.1?.id == meeting.id)
            #expect(result.1?.workspaceId == meeting.workspaceId)
            #expect(result.1?.name == meeting.name)
        }

        @Test
        func meetingRecordingStartedAtMigrationBackfillsEarliestSessionAndAddsIndex() throws {
            let queue = try DatabaseQueue()
            try AppDatabaseManager.migrator.migrate(queue, upTo: "v33_sharedOrganizationDomains")
            let workspaceID = UUID.v7()
            let meetingID = UUID.v7()
            let unrecordedMeetingID = UUID.v7()
            let placeholderSessionID = UUID.v7()
            let createdAt = Date(timeIntervalSince1970: 1_800_000_000)
            let firstRecordingStartedAt = createdAt.addingTimeInterval(60)
            let secondRecordingStartedAt = createdAt.addingTimeInterval(120)

            try queue.write { db in
                let workspace = WorkspaceRecord(
                    id: workspaceID,
                    path: "/tmp/recording-start-migration",
                    name: "Workspace",
                    createdAt: createdAt,
                    lastOpenedAt: createdAt
                )
                try insertLegacyWorkspace(workspace, in: db)
                try db.execute(
                    sql: """
                    INSERT INTO meetings (id, vaultId, name, createdAt, updatedAt)
                    VALUES (?, ?, ?, ?, ?), (?, ?, ?, ?, ?)
                    """,
                    arguments: [
                        meetingID, workspaceID, "Migrated", createdAt, createdAt,
                        unrecordedMeetingID, workspaceID, "Unrecorded", createdAt, createdAt,
                    ]
                )
                for startedAt in [secondRecordingStartedAt, firstRecordingStartedAt] {
                    try db.execute(sql: """
                    INSERT INTO recording_sessions(id, meetingId, startedAt, endedAt, duration, offsetSeconds, createdAt, updatedAt)
                    VALUES (?, ?, ?, ?, 30, 0, ?, ?)
                    """, arguments: [UUID.v7(), meetingID, startedAt, startedAt.addingTimeInterval(30), startedAt, startedAt])
                }
                try db.execute(sql: """
                INSERT INTO recording_sessions(id, meetingId, startedAt, offsetSeconds, createdAt, updatedAt)
                VALUES (?, ?, ?, 0, ?, ?)
                """, arguments: [placeholderSessionID, unrecordedMeetingID, createdAt, createdAt, createdAt])
                try db.execute(
                    sql: """
                    INSERT INTO recording_audio_segments (
                        id, recordingSessionId, source, segmentIndex, generationId, state,
                        partialRelativePath, finalRelativePath, sampleRate, channelCount,
                        sessionStartOffsetSeconds, createdAt, updatedAt
                    )
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    """,
                    arguments: [
                        UUID.v7(), placeholderSessionID, "microphone", 0, UUID.v7(), "recording",
                        "empty.partial.caf", "empty.caf", 48000, 1, 0, createdAt, createdAt,
                    ]
                )
            }

            try AppDatabaseManager.migrator.migrate(queue)

            let result = try queue.read { db in
                let meeting = try MeetingRecord.fetchOne(db, key: meetingID)
                let unrecordedMeeting = try MeetingRecord.fetchOne(db, key: unrecordedMeetingID)
                let indexSQL = try String.fetchOne(
                    db,
                    sql: "SELECT sql FROM sqlite_master WHERE name = ?",
                    arguments: ["meetings_on_workspace_id_recordingStartedAt_createdAt_id"]
                )
                let projectIndexSQL = try String.fetchOne(
                    db,
                    sql: "SELECT sql FROM sqlite_master WHERE name = ?",
                    arguments: ["meetings_on_projectId_recordingStartedAt_createdAt_id"]
                )
                return try (
                    #require(meeting),
                    #require(unrecordedMeeting),
                    #require(indexSQL),
                    #require(projectIndexSQL)
                )
            }

            #expect(result.0.createdAt == createdAt)
            #expect(result.0.recordingStartedAt == firstRecordingStartedAt)
            #expect(result.1.recordingStartedAt == nil)
            #expect(result.2.contains("COALESCE(recordingStartedAt, createdAt)"))
            #expect(result.3.contains("COALESCE(recordingStartedAt, createdAt)"))
        }

        @Test
        func projectHierarchyMigrationPreservesUUIDsAndSynthesizesIntermediateProjects() throws {
            let queue = try DatabaseQueue()
            let workspaceID = UUID.v7()
            let childID = UUID.v7()
            let existingSiblingID = UUID.v7()
            let meetingID = UUID.v7()
            try queue.write { db in
                try db.execute(sql: """
                CREATE TABLE vaults (
                    id BLOB PRIMARY KEY,
                    path TEXT NOT NULL,
                    name TEXT NOT NULL,
                    createdAt DATETIME NOT NULL,
                    lastOpenedAt DATETIME NOT NULL
                );
                CREATE TABLE projects (
                    id BLOB PRIMARY KEY,
                    vaultId BLOB NOT NULL,
                    name TEXT NOT NULL,
                    createdAt DATETIME NOT NULL,
                    googleDriveFolderId TEXT,
                    missingOnDisk BOOLEAN NOT NULL DEFAULT 0,
                    description TEXT NOT NULL DEFAULT '',
                    legacyContextMigrated BOOLEAN NOT NULL DEFAULT 0,
                    UNIQUE(vaultId, name)
                );
                CREATE TABLE meetings (
                    id BLOB PRIMARY KEY,
                    vaultId BLOB NOT NULL,
                    projectId BLOB REFERENCES projects(id) ON DELETE SET NULL
                );
                """)
                try db.execute(
                    sql: "INSERT INTO vaults VALUES (?, ?, ?, ?, ?)",
                    arguments: [workspaceID, "/tmp/workspace", "Workspace", Date.now, Date.now]
                )
                try db.execute(
                    sql: """
                    INSERT INTO projects (
                        id, vaultId, name, createdAt, googleDriveFolderId,
                        missingOnDisk, description, legacyContextMigrated
                    )
                    VALUES (?, ?, ?, ?, ?, 0, ?, 1)
                    """,
                    arguments: [childID, workspaceID, "Acme/Platform/API", Date.now, "drive-id", "Preserved"]
                )
                try db.execute(
                    sql: """
                    INSERT INTO projects (
                        id, vaultId, name, createdAt, googleDriveFolderId,
                        missingOnDisk, description, legacyContextMigrated
                    )
                    VALUES (?, ?, ?, ?, NULL, 0, '', 1)
                    """,
                    arguments: [existingSiblingID, workspaceID, "Acme/API", Date.now]
                )
                try db.execute(
                    sql: "INSERT INTO meetings (id, vaultId, projectId) VALUES (?, ?, ?)",
                    arguments: [meetingID, workspaceID, childID]
                )

                try ProjectHierarchyMigration.migrate(in: db)
                try WorkspaceNamingMigration.migrate(in: db)
                // Decode this historical migration's result with the current record model.
                try db.execute(sql: "ALTER TABLE projects ADD COLUMN legacyAppearanceMigrated BOOLEAN NOT NULL DEFAULT 0")
            }

            let result = try queue.read { db in
                try (
                    ProjectRecord.fetchResolvedAll(workspaceId: workspaceID, in: db),
                    UUID.fetchOne(db, sql: "SELECT projectId FROM meetings WHERE id = ?", arguments: [meetingID])
                )
            }
            let projects = result.0
            let child = try #require(projects.first(where: { $0.id == childID }))
            #expect(projects.map(\.path) == ["Acme", "Acme/API", "Acme/API (2)", "Acme/Platform"])
            #expect(child.path == "Acme/API (2)")
            #expect(child.description == "Preserved")
            #expect(child.projectType == nil)
            #expect(child.revision == 2)
            #expect(ProjectRecord.effectiveType(for: childID, records: projects)?.type == .undefined)
            #expect(result.1 == childID)
            #expect(projects.first(where: { $0.id == existingSiblingID })?.path == "Acme/API")
        }

        @Test
        func projectHierarchyMigrationPreservesLegacyCaseCollisions() throws {
            let queue = try DatabaseQueue()
            let workspaceURL = URL.temporaryDirectory
                .appending(path: "dahlia-project-migration-\(UUID.v7().uuidString)", directoryHint: .isDirectory)
            let workspaceID = UUID.v7()
            let firstID = UUID.v7()
            let secondID = UUID.v7()
            let meetingID = UUID.v7()
            defer { try? FileManager.default.removeItem(at: workspaceURL) }
            try FileManager.default.createDirectory(
                at: workspaceURL.appending(path: "acme", directoryHint: .isDirectory),
                withIntermediateDirectories: true
            )
            try Data("Legacy Summary".utf8).write(
                to: workspaceURL.appending(path: "acme/Note.md"),
                options: .atomic
            )
            try queue.write { db in
                try db.execute(sql: """
                CREATE TABLE vaults (
                    id BLOB PRIMARY KEY,
                    path TEXT NOT NULL,
                    name TEXT NOT NULL,
                    createdAt DATETIME NOT NULL,
                    lastOpenedAt DATETIME NOT NULL
                );
                CREATE TABLE projects (
                    id BLOB PRIMARY KEY,
                    vaultId BLOB NOT NULL,
                    name TEXT NOT NULL,
                    createdAt DATETIME NOT NULL,
                    googleDriveFolderId TEXT,
                    missingOnDisk BOOLEAN NOT NULL DEFAULT 0,
                    description TEXT NOT NULL DEFAULT '',
                    legacyContextMigrated BOOLEAN NOT NULL DEFAULT 0,
                    UNIQUE(vaultId, name)
                );
                CREATE TABLE meetings (
                    id BLOB PRIMARY KEY,
                    vaultId BLOB NOT NULL,
                    projectId BLOB
                );
                CREATE TABLE summary_exports (
                    meetingId BLOB NOT NULL,
                    type TEXT NOT NULL,
                    url TEXT NOT NULL,
                    createdAt DATETIME NOT NULL,
                    updatedAt DATETIME NOT NULL,
                    PRIMARY KEY (meetingId, type)
                );
                """)
                try db.execute(
                    sql: "INSERT INTO vaults VALUES (?, ?, ?, ?, ?)",
                    arguments: [workspaceID, workspaceURL.path, "Workspace", Date.now, Date.now]
                )
                for (id, name) in [(firstID, "Acme"), (secondID, "acme")] {
                    try db.execute(
                        sql: """
                        INSERT INTO projects (
                            id, vaultId, name, createdAt, googleDriveFolderId,
                            missingOnDisk, description, legacyContextMigrated
                        )
                        VALUES (?, ?, ?, ?, NULL, 0, '', 1)
                        """,
                        arguments: [id, workspaceID, name, Date.now]
                    )
                }
                try db.execute(
                    sql: "INSERT INTO meetings VALUES (?, ?, ?)",
                    arguments: [meetingID, workspaceID, secondID]
                )
                try SummaryExportRecord(
                    meetingId: meetingID,
                    type: .workspace,
                    url: "vault:///acme/Note.md",
                    createdAt: .now,
                    updatedAt: .now
                ).insert(db)

                try ProjectHierarchyMigration.migrate(in: db)
                try WorkspaceNamingMigration.migrate(in: db)
                // Decode this historical migration's result with the current record model.
                try db.execute(sql: "ALTER TABLE projects ADD COLUMN legacyAppearanceMigrated BOOLEAN NOT NULL DEFAULT 0")
            }

            let result = try queue.read { db in
                try (
                    ProjectRecord.fetchResolvedAll(workspaceId: workspaceID, in: db),
                    SummaryExportRecord.fetchOne(meetingId: meetingID, type: .workspace, in: db)
                )
            }
            let projects = result.0
            #expect(Set(projects.map(\.id)) == [firstID, secondID])
            #expect(Set(projects.map(\.nameKey)).count == 2)
            #expect(result.1?.workspaceRelativePath == "acme/Note.md")
            #expect(FileManager.default.fileExists(atPath: workspaceURL.appending(path: "acme/Note.md").path))
        }

        @Test
        func deletingWorkspaceCascadesThroughNestedProjects() async throws {
            let database = try AppDatabaseManager(path: ":memory:")
            let repository = database.dbQueue
            let workspace = WorkspaceRecord(
                id: .v7(),
                path: "/tmp/nested-project-workspace",
                name: "Nested",
                createdAt: .now,
                lastOpenedAt: .now
            )
            try WorkspaceStore(database: repository).insertWorkspace(workspace)
            let root = try ProjectStore(dbQueue: repository).createProject(
                workspaceId: workspace.id,
                parentProjectId: nil,
                name: "Root",
                description: "",
                projectType: .customer
            )
            _ = try ProjectStore(dbQueue: repository).createProject(
                workspaceId: workspace.id,
                parentProjectId: root.id,
                name: "Child",
                description: "",
                projectType: nil
            )

            try await MeetingDeletionStore(database: repository).deleteWorkspace(id: workspace.id)

            let counts = try await database.dbQueue.read { db in
                try (
                    Int.fetchOne(db, sql: "SELECT COUNT(*) FROM workspaces WHERE id = ?", arguments: [workspace.id]) ?? -1,
                    Int.fetchOne(db, sql: "SELECT COUNT(*) FROM projects WHERE workspace_id = ?", arguments: [workspace.id]) ?? -1
                )
            }
            #expect(counts.0 == 0)
            #expect(counts.1 == 0)
        }

        @Test
        func databaseBoundaryEnforcesOneSubprojectLevel() throws {
            let database = try AppDatabaseManager(path: ":memory:")
            let repository = database.dbQueue
            let workspace = WorkspaceRecord(
                id: .v7(),
                path: "/tmp/project-depth-boundary",
                name: "Depth",
                createdAt: .now,
                lastOpenedAt: .now
            )
            try WorkspaceStore(database: repository).insertWorkspace(workspace)
            let root = try ProjectStore(dbQueue: repository).createProject(
                workspaceId: workspace.id,
                parentProjectId: nil,
                name: "Root",
                description: "",
                projectType: .customer
            )
            let child = try ProjectStore(dbQueue: repository).createProject(
                workspaceId: workspace.id,
                parentProjectId: root.id,
                name: "Child",
                description: "",
                projectType: nil
            )
            #expect(throws: ProjectWorkspaceError.typeOwnedByRoot) {
                try ProjectStore(dbQueue: repository).createProject(
                    workspaceId: workspace.id,
                    parentProjectId: root.id,
                    name: "Typed child",
                    description: "",
                    projectType: .personal
                )
            }
            let destination = try ProjectStore(dbQueue: repository).createProject(
                workspaceId: workspace.id,
                parentProjectId: nil,
                name: "Destination",
                description: "",
                projectType: .internal
            )

            #expect(throws: DatabaseError.self) {
                try database.dbQueue.write { db in
                    try ProjectRecord(
                        id: .v7(),
                        workspaceId: workspace.id,
                        parentProjectId: child.id,
                        name: "Grandchild",
                        createdAt: .now,
                        projectType: nil
                    ).insert(db)
                }
            }
            #expect(throws: DatabaseError.self) {
                try database.dbQueue.write { db in
                    try db.execute(
                        sql: "UPDATE projects SET parentProjectId = ?, projectType = NULL WHERE id = ?",
                        arguments: [destination.id, root.id]
                    )
                }
            }
            let childlessRoot = try ProjectStore(dbQueue: repository).createProject(
                workspaceId: workspace.id,
                parentProjectId: nil,
                name: "Childless",
                description: "",
                projectType: .personal
            )
            try database.dbQueue.write { db in
                try db.execute(
                    sql: "UPDATE projects SET parentProjectId = ?, projectType = NULL WHERE id = ?",
                    arguments: [destination.id, childlessRoot.id]
                )
            }
            #expect(try ProjectStore(dbQueue: repository).fetchProject(id: childlessRoot.id)?.parentProjectId == destination.id)
        }

        @Test
        func databaseBoundaryRejectsInvalidProjectParentsAndAllowsDuplicateRoots() throws {
            let database = try AppDatabaseManager(path: ":memory:")
            let repository = database.dbQueue
            let firstWorkspace = WorkspaceRecord(
                id: .v7(),
                path: "/tmp/project-parent-boundary",
                name: "First",
                createdAt: .now,
                lastOpenedAt: .now
            )
            let secondWorkspace = WorkspaceRecord(
                id: .v7(),
                path: "/tmp/project-parent-boundary-other",
                name: "Other",
                createdAt: .now,
                lastOpenedAt: .now
            )
            try WorkspaceStore(database: repository).insertWorkspace(firstWorkspace)
            try WorkspaceStore(database: repository).insertWorkspace(secondWorkspace)
            let root = try ProjectStore(dbQueue: repository).createProject(
                workspaceId: firstWorkspace.id,
                parentProjectId: nil,
                name: "Root",
                description: "",
                projectType: .customer
            )
            let otherRoot = try ProjectStore(dbQueue: repository).createProject(
                workspaceId: secondWorkspace.id,
                parentProjectId: nil,
                name: "Other root",
                description: "",
                projectType: .undefined
            )

            #expect(throws: DatabaseError.self) {
                try database.dbQueue.write { db in
                    try db.execute(
                        sql: "UPDATE projects SET parentProjectId = id, projectType = NULL WHERE id = ?",
                        arguments: [root.id]
                    )
                }
            }
            #expect(throws: DatabaseError.self) {
                try database.dbQueue.write { db in
                    try db.execute(
                        sql: "UPDATE projects SET parentProjectId = ?, projectType = NULL WHERE id = ?",
                        arguments: [otherRoot.id, root.id]
                    )
                }
            }
            let duplicate = try ProjectStore(dbQueue: repository).createProject(
                workspaceId: firstWorkspace.id,
                parentProjectId: nil,
                name: "root",
                description: "",
                projectType: .undefined
            )
            #expect(duplicate.id != root.id)
        }

        @Test
        func rootProjectRequiresExplicitTypeAtDatabaseBoundary() throws {
            let database = try AppDatabaseManager(path: ":memory:")
            let workspaceID = UUID.v7()
            try database.dbQueue.write { db in
                try WorkspaceRecord(
                    id: workspaceID,
                    path: "/tmp/project-type-constraint",
                    name: "Type constraint",
                    createdAt: .now,
                    lastOpenedAt: .now
                ).insert(db)
            }

            #expect(throws: DatabaseError.self) {
                try database.dbQueue.write { db in
                    try db.execute(
                        sql: """
                        INSERT INTO projects (
                            id, workspace_id, parentProjectId, name, nameKey, createdAt,
                            description, projectType, revision
                        )
                        VALUES (?, ?, NULL, ?, ?, ?, '', NULL, 1)
                        """,
                        arguments: [
                            UUID.v7(),
                            workspaceID,
                            "Invalid root",
                            DahliaProjectName.siblingKey("Invalid root"),
                            Date.now,
                        ]
                    )
                }
            }
        }

        @Test
        func projectNameConstraintsRejectInvalidDirectWrites() throws {
            let database = try AppDatabaseManager(path: ":memory:")
            let workspaceID = UUID.v7()
            try database.dbQueue.write { db in
                try WorkspaceRecord(
                    id: workspaceID,
                    path: "/tmp/project-leaf-constraint",
                    name: "Leaf constraint",
                    createdAt: .now,
                    lastOpenedAt: .now
                ).insert(db)
            }

            let invalidNames = [
                "", " ", ".", "..", ".hidden", "_internal", "a/b", "a:b",
                "control\u{001F}", String(repeating: "a", count: 256),
            ]
            for invalidName in invalidNames {
                #expect(throws: DatabaseError.self) {
                    try database.dbQueue.write { db in
                        try db.execute(
                            sql: """
                            INSERT INTO projects (
                                id, workspace_id, parentProjectId, name, nameKey, createdAt,
                                description, projectType, revision
                            )
                            VALUES (?, ?, NULL, ?, ?, ?, '', 'undefined', 1)
                            """,
                            arguments: [UUID.v7(), workspaceID, invalidName, "invalid-key", Date.now]
                        )
                    }
                }
            }
        }

        @Test
        func hierarchyMigrationDropsCrossWorkspaceMeetingMembership() throws {
            let queue = try DatabaseQueue()
            let firstWorkspaceID = UUID.v7()
            let secondWorkspaceID = UUID.v7()
            let projectID = UUID.v7()
            let meetingID = UUID.v7()
            try queue.write { db in
                try db.execute(sql: """
                CREATE TABLE vaults (
                    id BLOB PRIMARY KEY,
                    path TEXT NOT NULL,
                    name TEXT NOT NULL,
                    createdAt DATETIME NOT NULL,
                    lastOpenedAt DATETIME NOT NULL
                );
                CREATE TABLE projects (
                    id BLOB PRIMARY KEY,
                    vaultId BLOB NOT NULL,
                    name TEXT NOT NULL,
                    createdAt DATETIME NOT NULL,
                    googleDriveFolderId TEXT,
                    missingOnDisk BOOLEAN NOT NULL DEFAULT 0,
                    description TEXT NOT NULL DEFAULT '',
                    legacyContextMigrated BOOLEAN NOT NULL DEFAULT 0
                );
                CREATE TABLE meetings (
                    id BLOB PRIMARY KEY,
                    vaultId BLOB NOT NULL,
                    projectId BLOB
                );
                """)
                for (id, path) in [(firstWorkspaceID, "/tmp/first"), (secondWorkspaceID, "/tmp/second")] {
                    try db.execute(
                        sql: "INSERT INTO vaults VALUES (?, ?, ?, ?, ?)",
                        arguments: [id, path, path, Date.now, Date.now]
                    )
                }
                try db.execute(
                    sql: "INSERT INTO projects VALUES (?, ?, ?, ?, NULL, 0, '', 1)",
                    arguments: [projectID, secondWorkspaceID, "Other", Date.now]
                )
                try db.execute(
                    sql: "INSERT INTO meetings VALUES (?, ?, ?)",
                    arguments: [meetingID, firstWorkspaceID, projectID]
                )

                try ProjectHierarchyMigration.migrate(in: db)
                try WorkspaceNamingMigration.migrate(in: db)
                // Decode this historical migration's result with the current record model.
                try db.execute(sql: "ALTER TABLE projects ADD COLUMN legacyAppearanceMigrated BOOLEAN NOT NULL DEFAULT 0")
            }

            let membership = try queue.read { db in
                try UUID.fetchOne(db, sql: "SELECT projectId FROM meetings WHERE id = ?", arguments: [meetingID])
            }
            #expect(membership == nil)
        }

        @Test
        func legacyProjectSchemaUpgradesWithoutLosingProjectIdentity() throws {
            let databaseURL = URL.temporaryDirectory
                .appending(path: UUID().uuidString)
                .appendingPathExtension("sqlite")
            let projectId = UUID.v7()
            let workspaceId = UUID.v7()
            defer { try? FileManager.default.removeItem(at: databaseURL) }

            let legacyQueue = try DatabaseQueue(path: databaseURL.path)
            try legacyQueue.write { db in
                try db.execute(
                    sql: """
                    CREATE TABLE vaults (
                        id BLOB PRIMARY KEY,
                        path TEXT NOT NULL UNIQUE,
                        name TEXT NOT NULL,
                        createdAt DATETIME NOT NULL,
                        lastOpenedAt DATETIME NOT NULL
                    );
                    CREATE TABLE projects (
                        id BLOB PRIMARY KEY,
                        vaultId BLOB NOT NULL,
                        name TEXT NOT NULL,
                        createdAt DATETIME NOT NULL,
                        googleDriveFolderId TEXT,
                        missingOnDisk BOOLEAN NOT NULL DEFAULT 0,
                        UNIQUE(vaultId, name)
                    )
                    """
                )
                try db.execute(
                    sql: "INSERT INTO vaults VALUES (?, ?, ?, ?, ?)",
                    arguments: [workspaceId, "/tmp/existing-project-workspace", "Existing", Date.now, Date.now]
                )
                try db.create(table: "grdb_migrations") { table in
                    table.column("identifier", .text).primaryKey()
                }
                for migration in [
                    "v3_googleDriveFolderSchema",
                    "v4_instructionsSchema",
                    "v5_summaryGoogleFileId",
                    "v6_transcriptSegmentTranslation",
                    "v7_normalizeLegacyMeetingStatus",
                    "v8_recordingSessions",
                    "v9_summaryDocument",
                    "v10_batchTranscription",
                    "v11_batchAudioStorageLocation",
                    "v12_batchTranscriptionDiscard",
                    "v13_summaryVaultRelativePath",
                ] {
                    try db.execute(sql: "INSERT INTO grdb_migrations (identifier) VALUES (?)", arguments: [migration])
                }
                try db.execute(
                    sql: """
                    INSERT INTO projects (id, vaultId, name, createdAt, googleDriveFolderId, missingOnDisk)
                    VALUES (?, ?, ?, ?, ?, ?)
                    """,
                    arguments: [projectId, workspaceId, "Existing Project", Date.now, "folder-123", false]
                )
            }

            let migrated = try AppDatabaseManager(path: databaseURL.path)
            let result = try migrated.dbQueue.read { db in
                try (
                    Row.fetchOne(
                        db,
                        sql: "SELECT * FROM projects WHERE id = ?",
                        arguments: [projectId]
                    ),
                    String.fetchAll(db, sql: "SELECT name FROM pragma_table_info('projects')")
                )
            }

            let existingRow = try #require(result.0)
            let existingProject = try ProjectRecord(row: existingRow)
            #expect(existingProject.id == projectId)
            #expect(existingProject.name == "Existing Project")
            #expect(existingProject.description.isEmpty)
            #expect(!result.1.contains("googleDriveFolderId"))
            #expect(!result.1.contains("missingOnDisk"))
            #expect(!result.1.contains("legacyContextMigrated"))
        }

        @Test
        func existingV17AudioRowsSurviveSegmentedAudioMigration() throws {
            let databaseURL = URL.temporaryDirectory
                .appending(path: UUID.v7().uuidString)
                .appendingPathExtension("sqlite")
            defer { try? FileManager.default.removeItem(at: databaseURL) }
            let sessionId = UUID.v7()
            let fileId = UUID.v7()
            let createdAt = Date(timeIntervalSince1970: 1_776_384_000)
            let queue = try DatabaseQueue(path: databaseURL.path)
            try queue.write { db in
                try db.create(table: "recording_sessions") { table in
                    table.primaryKey("id", .blob)
                }
                try db.create(table: "recording_audio_files") { table in
                    table.primaryKey("id", .blob)
                    table.column("recordingSessionId", .blob).notNull()
                    table.column("source", .text).notNull()
                    table.column("storageLocation", .text).notNull()
                    table.column("relativePath", .text).notNull()
                    table.column("sampleRate", .double).notNull()
                    table.column("channelCount", .integer).notNull()
                    table.column("finalizedAt", .datetime)
                    table.column("totalFrameCount", .integer)
                    table.column("createdAt", .datetime).notNull()
                    table.column("updatedAt", .datetime).notNull()
                    table.uniqueKey(["recordingSessionId", "source"])
                }
                try db.create(table: "grdb_migrations") { table in
                    table.column("identifier", .text).primaryKey()
                }
                let migrations = [
                    "v3_googleDriveFolderSchema",
                    "v4_instructionsSchema",
                    "v5_summaryGoogleFileId",
                    "v6_transcriptSegmentTranslation",
                    "v7_normalizeLegacyMeetingStatus",
                    "v8_recordingSessions",
                    "v9_summaryDocument",
                    "v10_batchTranscription",
                    "v11_batchAudioStorageLocation",
                    "v12_batchTranscriptionDiscard",
                    "v13_summaryVaultRelativePath",
                    "v14_projectDescription",
                    "v15_calendarEventIdentity",
                    "v16_calendarEventURL",
                    "v17_calendarEventIntegrity",
                ]
                for migration in migrations {
                    try db.execute(
                        sql: "INSERT INTO grdb_migrations (identifier) VALUES (?)",
                        arguments: [migration]
                    )
                }
                try db.execute(sql: "INSERT INTO recording_sessions (id) VALUES (?)", arguments: [sessionId])
                try db.execute(
                    sql: """
                    INSERT INTO recording_audio_files (
                        id, recordingSessionId, source, storageLocation, relativePath,
                        sampleRate, channelCount, finalizedAt, totalFrameCount, createdAt, updatedAt
                    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    """,
                    arguments: [
                        fileId,
                        sessionId,
                        RecordingAudioSource.microphone.rawValue,
                        RecordingAudioStorageLocation.managed.rawValue,
                        "legacy/microphone.caf",
                        16000,
                        1,
                        createdAt,
                        320,
                        createdAt,
                        createdAt,
                    ]
                )
            }

            let migrated = try AppDatabaseManager(path: databaseURL.path)
            let result = try migrated.dbQueue.read { db in
                try (
                    Row.fetchOne(db, sql: "SELECT * FROM recording_audio_files WHERE id = ?", arguments: [fileId]),
                    db.tableExists("recording_audio_segments")
                )
            }
            let row = try #require(result.0)
            #expect(row["relativePath"] == "legacy/microphone.caf")
            #expect(row["totalFrameCount"] == 320 as Int64?)
            #expect(result.1)
        }

        @Test
        // This fixture spells out the complete v7 schema and migrated data assertions.

        func existingV7DatabaseBackfillsRecordingSessionsWithoutDataLoss() throws {
            let databaseURL = URL(fileURLWithPath: NSTemporaryDirectory())
                .appendingPathComponent(UUID().uuidString)
                .appendingPathExtension("sqlite")
            let meetingID = UUID.v7()
            let workspaceID = UUID.v7()
            let segmentID = UUID.v7()
            let screenshotID = UUID.v7()
            let meetingStart = Date(timeIntervalSince1970: 1_776_384_000)
            let segmentStart = meetingStart.addingTimeInterval(5)
            let segmentEnd = meetingStart.addingTimeInterval(20)

            defer { try? FileManager.default.removeItem(at: databaseURL) }

            let legacyQueue = try DatabaseQueue(path: databaseURL.path)
            try legacyQueue.write { db in
                try db
                    .execute(
                        sql: "CREATE TABLE vaults (id BLOB PRIMARY KEY, path TEXT NOT NULL, name TEXT NOT NULL, createdAt DATETIME NOT NULL, lastOpenedAt DATETIME NOT NULL)"
                    )
                try db.execute(
                    sql: "INSERT INTO vaults VALUES (?, ?, ?, ?, ?)",
                    arguments: [workspaceID, "/tmp/legacy", "Legacy", meetingStart, meetingStart]
                )
                try db.execute(
                    sql: """
                    CREATE TABLE meetings (
                        id BLOB PRIMARY KEY,
                        vaultId BLOB NOT NULL,
                        projectId BLOB,
                        name TEXT NOT NULL DEFAULT '',
                        status TEXT NOT NULL DEFAULT 'READY',
                        duration DOUBLE,
                        createdAt DATETIME NOT NULL,
                        updatedAt DATETIME NOT NULL
                    )
                    """
                )
                try db.execute(
                    sql: """
                    CREATE TABLE transcript_segments (
                        id BLOB PRIMARY KEY,
                        meetingId BLOB NOT NULL,
                        startTime DATETIME NOT NULL,
                        endTime DATETIME,
                        text TEXT NOT NULL,
                        translatedText TEXT,
                        isConfirmed BOOLEAN NOT NULL DEFAULT 0,
                        speakerLabel TEXT
                    )
                    """
                )
                try db.execute(
                    sql: """
                    CREATE TABLE screenshots (
                        id BLOB PRIMARY KEY,
                        meetingId BLOB NOT NULL,
                        capturedAt DATETIME NOT NULL,
                        imageData BLOB NOT NULL,
                        mimeType TEXT NOT NULL
                    )
                    """
                )
                try db.create(table: "grdb_migrations") { t in
                    t.column("identifier", .text).primaryKey()
                }
                for migration in [
                    "v3_googleDriveFolderSchema",
                    "v4_instructionsSchema",
                    "v5_summaryGoogleFileId",
                    "v6_transcriptSegmentTranslation",
                    "v7_normalizeLegacyMeetingStatus",
                ] {
                    try db.execute(sql: "INSERT INTO grdb_migrations (identifier) VALUES (?)", arguments: [migration])
                }
                try db.execute(
                    sql: """
                    INSERT INTO meetings (id, vaultId, name, status, duration, createdAt, updatedAt)
                    VALUES (?, ?, ?, ?, ?, ?, ?)
                    """,
                    arguments: [meetingID, workspaceID, "Legacy", MeetingStatus.ready.rawValue, nil as TimeInterval?, meetingStart, meetingStart]
                )
                try db.execute(
                    sql: """
                    INSERT INTO transcript_segments (id, meetingId, startTime, endTime, text, isConfirmed, speakerLabel)
                    VALUES (?, ?, ?, ?, ?, ?, ?)
                    """,
                    arguments: [segmentID, meetingID, segmentStart, segmentEnd, "Hello world", true, "mic"]
                )
                try db.execute(
                    sql: """
                    INSERT INTO screenshots (id, meetingId, capturedAt, imageData, mimeType)
                    VALUES (?, ?, ?, ?, ?)
                    """,
                    arguments: [screenshotID, meetingID, segmentStart, Data([0x00]), "image/png"]
                )
            }

            let migrated = try AppDatabaseManager(path: databaseURL.path)
            let result = try migrated.dbQueue.read { db in
                let sessions = try RecordingSessionRecord.filter(Column("meetingId") == meetingID).fetchAll(db)
                let segment = try Row.fetchOne(db, sql: "SELECT * FROM transcript_segments WHERE id = ?", arguments: [segmentID])
                let screenshot = try MeetingScreenshotRecord.fetchOne(db, key: screenshotID)
                return try (
                    sessions,
                    #require(segment),
                    #require(screenshot)
                )
            }

            let session = try #require(result.0.first)
            #expect(result.0.count == 1)
            #expect(session.startedAt == segmentStart)
            #expect(session.duration == 15)
            #expect(session.offsetSeconds == 0)
            #expect(session.transcriptionMode == .realtime)
            #expect(result.1["sessionId"] as UUID? == session.id)
            #expect(result.1["text"] as String? == "Hello world")
            #expect(result.2.sessionId == session.id)
        }

        @Test
        func existingV3DatabaseMigratesInstructionsTable() throws {
            let databaseURL = URL(fileURLWithPath: NSTemporaryDirectory())
                .appendingPathComponent(UUID().uuidString)
                .appendingPathExtension("sqlite")

            defer { try? FileManager.default.removeItem(at: databaseURL) }

            let legacyQueue = try DatabaseQueue(path: databaseURL.path)
            try legacyQueue.write { db in
                try db.create(table: "vaults") { t in
                    t.primaryKey("id", .blob)
                    t.column("path", .text).notNull().unique()
                    t.column("name", .text).notNull()
                    t.column("createdAt", .datetime).notNull()
                    t.column("lastOpenedAt", .datetime).notNull()
                }
                try db.create(table: "grdb_migrations") { t in
                    t.column("identifier", .text).primaryKey()
                }
                try db.execute(
                    sql: "INSERT INTO grdb_migrations (identifier) VALUES (?)",
                    arguments: ["v3_googleDriveFolderSchema"]
                )
            }

            let migrated = try AppDatabaseManager(path: databaseURL.path)
            let tables = try migrated.dbQueue.read { db in
                try String.fetchAll(db, sql: "SELECT name FROM sqlite_master WHERE type = 'table'")
            }

            #expect(tables.contains("instructions"))
        }

        @Test
        func existingV3DatabasePreservesExistingDataDuringMigration() throws {
            let databaseURL = URL(fileURLWithPath: NSTemporaryDirectory())
                .appendingPathComponent(UUID().uuidString)
                .appendingPathExtension("sqlite")
            let legacyWorkspaceID = UUID.v7()
            let createdAt = Date.now

            defer { try? FileManager.default.removeItem(at: databaseURL) }

            let legacyQueue = try DatabaseQueue(path: databaseURL.path)
            try legacyQueue.write { db in
                try db.create(table: "vaults") { t in
                    t.primaryKey("id", .blob)
                    t.column("path", .text).notNull().unique()
                    t.column("name", .text).notNull()
                    t.column("createdAt", .datetime).notNull()
                    t.column("lastOpenedAt", .datetime).notNull()
                }
                try db.create(table: "grdb_migrations") { t in
                    t.column("identifier", .text).primaryKey()
                }
                try db.execute(
                    sql: """
                    INSERT INTO vaults (id, path, name, createdAt, lastOpenedAt)
                    VALUES (?, ?, ?, ?, ?)
                    """,
                    arguments: [legacyWorkspaceID, "/tmp/legacy-workspace", "Legacy Workspace", createdAt, createdAt]
                )
                try db.execute(
                    sql: "INSERT INTO grdb_migrations (identifier) VALUES (?)",
                    arguments: ["v3_googleDriveFolderSchema"]
                )
            }

            let migrated = try AppDatabaseManager(path: databaseURL.path)
            let migratedWorkspace = try migrated.dbQueue.read { db in
                try Row.fetchOne(
                    db,
                    sql: "SELECT id, path, name FROM workspaces WHERE id = ?",
                    arguments: [legacyWorkspaceID]
                )
            }

            #expect(migratedWorkspace != nil)
            #expect(migratedWorkspace?["path"] == "/tmp/legacy-workspace")
            #expect(migratedWorkspace?["name"] == "Legacy Workspace")
        }

        @Test
        func existingV4DatabaseRemovesLegacySummaryColumns() throws {
            let databaseURL = URL(fileURLWithPath: NSTemporaryDirectory())
                .appendingPathComponent(UUID().uuidString)
                .appendingPathExtension("sqlite")

            defer { try? FileManager.default.removeItem(at: databaseURL) }

            let legacyQueue = try DatabaseQueue(path: databaseURL.path)
            try legacyQueue.write { db in
                try db.create(table: "summaries") { t in
                    t.primaryKey("meetingId", .blob)
                    t.column("title", .text).notNull().defaults(to: "")
                    t.column("summary", .text).notNull()
                    t.column("createdAt", .datetime).notNull()
                }
                try db.create(table: "grdb_migrations") { t in
                    t.column("identifier", .text).primaryKey()
                }
                try db.execute(
                    sql: "INSERT INTO grdb_migrations (identifier) VALUES (?), (?)",
                    arguments: ["v3_googleDriveFolderSchema", "v4_instructionsSchema"]
                )
            }

            let migrated = try AppDatabaseManager(path: databaseURL.path)
            let columns = try migrated.dbQueue.read { db in
                try String.fetchAll(db, sql: "SELECT name FROM pragma_table_info('summaries')")
            }

            #expect(columns == ["meetingId", "title", "document", "createdAt"])
        }

        @Test
        func existingV5DatabaseMigratesTranscriptTranslatedTextColumnWithoutDataLoss() throws {
            let databaseURL = URL(fileURLWithPath: NSTemporaryDirectory())
                .appendingPathComponent(UUID().uuidString)
                .appendingPathExtension("sqlite")
            let segmentID = UUID.v7()
            let meetingID = UUID.v7()
            let startTime = Date(timeIntervalSince1970: 1_776_384_000)

            defer { try? FileManager.default.removeItem(at: databaseURL) }

            let legacyQueue = try DatabaseQueue(path: databaseURL.path)
            try legacyQueue.write { db in
                try db.execute(
                    sql: """
                    CREATE TABLE transcript_segments (
                        id BLOB PRIMARY KEY,
                        meetingId BLOB NOT NULL,
                        startTime DATETIME NOT NULL,
                        endTime DATETIME,
                        text TEXT NOT NULL,
                        isConfirmed BOOLEAN NOT NULL DEFAULT 0,
                        speakerLabel TEXT
                    )
                    """
                )
                try db.create(table: "grdb_migrations") { t in
                    t.column("identifier", .text).primaryKey()
                }
                try db.execute(
                    sql: """
                    INSERT INTO transcript_segments (id, meetingId, startTime, text, isConfirmed, speakerLabel)
                    VALUES (?, ?, ?, ?, ?, ?)
                    """,
                    arguments: [segmentID, meetingID, startTime, "Hello world", true, "mic"]
                )
                try db.execute(
                    sql: "INSERT INTO grdb_migrations (identifier) VALUES (?), (?), (?)",
                    arguments: ["v3_googleDriveFolderSchema", "v4_instructionsSchema", "v5_summaryGoogleFileId"]
                )
            }

            let migrated = try AppDatabaseManager(path: databaseURL.path)
            let result = try migrated.dbQueue.read { db in
                try (
                    String.fetchAll(db, sql: "SELECT name FROM pragma_table_info('transcript_segments')"),
                    Row.fetchOne(db, sql: "SELECT text, translatedText FROM transcript_segments WHERE id = ?", arguments: [segmentID])
                )
            }

            #expect(result.0.contains("translatedText"))
            #expect(result.1?["text"] == "Hello world")
            #expect(result.1?["translatedText"] == nil as String?)
        }

        @Test
        func existingV8DatabaseDropsSummaryWithoutDocument() throws {
            let databaseURL = URL(fileURLWithPath: NSTemporaryDirectory())
                .appendingPathComponent(UUID().uuidString)
                .appendingPathExtension("sqlite")
            let meetingID = UUID.v7()
            let screenshotID = UUID.v7()
            let missingScreenshotID = UUID.v7()
            let createdAt = Date(timeIntervalSince1970: 1_783_536_000)

            defer { try? FileManager.default.removeItem(at: databaseURL) }

            let legacyQueue = try DatabaseQueue(path: databaseURL.path)
            try legacyQueue.write { db in
                try db.create(table: "screenshots") { t in
                    t.primaryKey("id", .blob)
                    t.column("meetingId", .blob).notNull()
                    t.column("sessionId", .blob)
                    t.column("capturedAt", .datetime).notNull()
                    t.column("imageData", .blob).notNull()
                    t.column("mimeType", .text).notNull()
                }
                try db.create(table: "summaries") { t in
                    t.primaryKey("meetingId", .blob)
                    t.column("title", .text).notNull().defaults(to: "")
                    t.column("summary", .text).notNull()
                    t.column("googleFileId", .text)
                    t.column("createdAt", .datetime).notNull()
                }
                try db.execute(
                    sql: """
                    INSERT INTO screenshots (id, meetingId, sessionId, capturedAt, imageData, mimeType)
                    VALUES (?, ?, ?, ?, ?, ?)
                    """,
                    arguments: [screenshotID, meetingID, nil as UUID?, createdAt, Data([0x00]), "image/jpeg"]
                )
                try db.execute(
                    sql: """
                    INSERT INTO summaries (meetingId, title, summary, googleFileId, createdAt)
                    VALUES (?, ?, ?, ?, ?)
                    """,
                    arguments: [
                        meetingID,
                        "Legacy",
                        "## Summary\n\n![[\(screenshotID.uuidString).jpeg|Valid]]\n\n![[\(missingScreenshotID.uuidString).jpeg]]",
                        "google-123",
                        createdAt,
                    ]
                )
                try db.create(table: "grdb_migrations") { t in
                    t.column("identifier", .text).primaryKey()
                }
                try db.execute(
                    sql: """
                    INSERT INTO grdb_migrations (identifier)
                    VALUES (?), (?), (?), (?), (?), (?)
                    """,
                    arguments: [
                        "v3_googleDriveFolderSchema",
                        "v4_instructionsSchema",
                        "v5_summaryGoogleFileId",
                        "v6_transcriptSegmentTranslation",
                        "v7_normalizeLegacyMeetingStatus",
                        "v8_recordingSessions",
                    ]
                )
            }

            let migrated = try AppDatabaseManager(path: databaseURL.path)
            let result = try migrated.dbQueue.read { db in
                try (
                    String.fetchAll(db, sql: "SELECT name FROM pragma_table_info('summaries')"),
                    SummaryRecord.fetchOne(db, key: meetingID),
                    SummaryExportRecord.fetchCount(db)
                )
            }

            #expect(result.0 == ["meetingId", "title", "document", "createdAt"])
            #expect(result.1 == nil)
            #expect(result.2 == 0)
        }
    }

#endif
