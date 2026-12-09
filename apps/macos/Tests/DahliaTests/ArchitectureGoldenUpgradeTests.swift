import DahliaStorage
@testable import DahliaAI
#if canImport(Testing)
    import DahliaFoundation
    import Foundation
    import GRDB
    import Testing
    @testable import Dahlia
    @testable import DahliaDomain
    @testable import DahliaUI

    struct ArchitectureGoldenUpgradeTests {
        @Test(arguments: ArchitectureGoldenFixture.generations)
        func shippedSchemaMatchesItsFrozenDatabase(generation: Int) throws {
            let fixture = try ArchitectureGoldenFixture.directory(generation).appending(path: "dahlia.sqlite")
            var configuration = AppDatabaseManager.configuration()
            configuration.readonly = true
            let frozen = try DatabaseQueue(path: fixture.path, configuration: configuration)
            defer { try? frozen.close() }
            let fresh = try DatabaseQueue(configuration: AppDatabaseManager.configuration())
            defer { try? fresh.close() }
            let identifier = try #require(ArchitectureGoldenFixture.migrations[generation])
            try AppDatabaseManager.migrator.migrate(fresh, upTo: identifier)
            let expected = try frozen.read { try ArchitectureGoldenFixture.schema(in: $0) }
            #expect(try fresh.read { try ArchitectureGoldenFixture.schema(in: $0) } == expected)
        }

        @Test(arguments: ArchitectureGoldenFixture.generations)
        func upgradePreservesDataAndSupportsAppMCPAndBackup(generation: Int) async throws {
            let root = try ArchitectureGoldenFixture.copy(generation)
            defer { try? FileManager.default.removeItem(at: root) }
            let url = root.appending(path: "dahlia.sqlite")
            let database = try AppDatabaseManager(path: url.path, usesDatabasePool: true)
            let searchIndexer = BackgroundJobWorker(
                dbQueue: database.dataStore,
                screenshotAnalyzer: ScreenshotAnalysisService(runtime: PiRuntimeService())
            )
            let expected = try JSONDecoder().decode([String: [String]].self, from: Data(contentsOf: root.appending(path: "expected.json")))
            let actual = try await database.dbQueue.read { db throws in
                #expect(try Row.fetchAll(db, sql: "PRAGMA foreign_key_check").isEmpty)
                #expect(try String.fetchOne(db, sql: "PRAGMA integrity_check") == "ok")
                return try ArchitectureGoldenFixture.rows(in: db)
            }
            #expect(Set(actual.keys) == Set(expected.keys))
            for (table, rows) in expected {
                #expect(actual[table] == rows, "Preserve v\(generation) \(table)")
            }
            try await appendRecording(in: database.dbQueue)
            await searchIndexer.drain()
            try await verifyMCP(databaseURL: url, root: root)
            let service = BackupService(dbQueue: database.dbQueue, applicationSupportURL: root)
            let backup = try await service.createGeneration(workspaceIds: [ArchitectureGoldenFixture.workspaceID])
            #expect(backup.isValid)
            try await restore(backup, service: service, database: database, root: root, databaseURL: url)
            try verifyOriginalFiles(in: root)
        }

        @Test
        func releasedFormatV5BackupRestoresWithCurrentCode() async throws {
            let root = try ArchitectureGoldenFixture.copy(74)
            defer { try? FileManager.default.removeItem(at: root) }
            let url = root.appending(path: "dahlia.sqlite")
            let database = try AppDatabaseManager(path: url.path)
            let service = BackupService(dbQueue: database.dbQueue, applicationSupportURL: root)
            let backup = try await service.importGeneration(from: root.appending(path: "format-v5.tar.gz"))
            #expect(backup.metadata?.formatVersion == 5)
            try await database.dbQueue.write { db in
                try db.execute(sql: "UPDATE meetings SET name = 'Changed after backup'")
            }
            try await restore(backup, service: service, database: database, root: root, databaseURL: url)
            let reopened = try AppDatabaseManager(path: url.path)
            defer { try? reopened.close() }
            #expect(try await reopened.dbQueue.read {
                try MeetingRecord.fetchOne($0, key: ArchitectureGoldenFixture.meetingID)?.name
            } == "Golden meeting 日本語")
            try verifyOriginalFiles(in: root)
        }

        private func appendRecording(in writer: any DatabaseWriter) async throws {
            let meetingID = UUID.v7()
            let sessionID = UUID.v7()
            let now = ArchitectureGoldenFixture.date.addingTimeInterval(60)
            try await writer.write { db in
                try MeetingRecord(
                    id: meetingID,
                    workspaceId: ArchitectureGoldenFixture.workspaceID,
                    name: "Appended recording",
                    createdAt: now,
                    updatedAt: now
                ).insert(db)
                try RecordingSessionRecord(
                    id: sessionID,
                    meetingId: meetingID,
                    startedAt: now,
                    endedAt: now.addingTimeInterval(1),
                    duration: 1,
                    offsetSeconds: 0,
                    createdAt: now,
                    updatedAt: now
                ).insert(db)
                try TranscriptSegmentRecord(id: sessionID, meetingId: meetingID, sessionId: sessionID, startTime: now).insert(db)
                try db.execute(
                    sql: "INSERT INTO transcript_segment_bodies(segmentId, text) VALUES (?, 'Appended transcript')",
                    arguments: [sessionID]
                )
            }
        }

        private func verifyMCP(databaseURL: URL, root: URL) async throws {
            let workspace = root.appending(path: "Workspace")
            try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
            let writer = try DatabaseQueue(path: databaseURL.path, configuration: AppDatabaseManager.configuration())
            defer { try? writer.close() }
            try await writer.write { db in
                try db.execute(sql: "UPDATE workspaces SET path = ? WHERE id = ?", arguments: [workspace.path, ArchitectureGoldenFixture.workspaceID])
            }
            let store = try MeetingAccessStore(databaseURL: databaseURL, workspaceID: ArchitectureGoldenFixture.workspaceID, allowsWrites: true)
            let found = try store.queryMeetings(MeetingQuery(query: "Golden"))
            #expect(found.meetings.map(\.id).contains(ArchitectureGoldenFixture.meetingID))
            let saved = try await writer.read { db in
                try #require(try TextContentAccess.summary(meetingId: ArchitectureGoldenFixture.meetingID, in: db))
            }
            let document = try SummaryDocument.decode(databaseJSON: saved.document)
            let markdown = ObsidianMarkdownSummaryRenderer.render(document: document, context: SummaryMarkdownRenderContext(
                meetingId: ArchitectureGoldenFixture.meetingID, createdAt: ArchitectureGoldenFixture.date
            ))
            let exported = try #require(try await WorkspaceSummaryExportService.exportSummary(.init(
                workspaceURL: workspace, workspaceID: ArchitectureGoldenFixture.workspaceID,
                meetingID: ArchitectureGoldenFixture.meetingID, dbQueue: writer, document: document,
                summaryFileName: markdown.fileName, summaryMarkdown: markdown.markdown
            )))
            let detail = try store.meeting(id: ArchitectureGoldenFixture.meetingID)
            #expect(detail.meeting.name == document.title)
            var changed = document
            let edited = "Edited through MCP after upgrade"
            changed.sections = [SummarySection(id: ArchitectureGoldenFixture.id(20), heading: "Decisions", blocks: [
                SummaryBlock(id: ArchitectureGoldenFixture.id(21), content: .paragraph(SummaryText(edited))),
            ])]
            _ = try store.updateMeetingSummary(
                meetingID: ArchitectureGoldenFixture.meetingID,
                expectedDocumentVersion: #require(detail.summaryVersion),
                document: changed
            )
            #expect(try String(contentsOf: exported.fileURL, encoding: .utf8).contains(edited))
            let created = try store.createProject(name: "MCP created", parentProjectID: nil, projectType: nil)
            #expect(try await writer.read { try ProjectRecord.fetchOne($0, key: created.project.projectID)?.name } == "MCP created")
        }

        private func restore(
            _ backup: BackupGeneration,
            service: BackupService,
            database: AppDatabaseManager,
            root: URL,
            databaseURL: URL
        ) async throws {
            let protected = try await database.dbQueue.read { db in
                try ArchitectureGoldenFixture.rows(in: db).filter { table, _ in
                    table.hasPrefix("agent_") || table == "agents" || table == "provider_accounts"
                        || [
                            "chat_threads",
                            "chat_items",
                            "chat_runs",
                            "recording_audio_segments",
                            "recording_archives",
                            "document_private_copies",
                            "document_recoveries",
                            "document_local_archives",
                            "meeting_canvases",
                            "artifacts",
                            "artifact_pages",
                            "meeting_artifacts",
                        ].contains(table)
                }
            }
            _ = try await service.prepareRestore(from: backup, requests: [WorkspaceBackupRestoreRequest(
                sourceWorkspaceId: ArchitectureGoldenFixture.workspaceID, targetWorkspaceId: ArchitectureGoldenFixture.workspaceID,
                mode: .overwrite, name: "Golden Workspace"
            )])
            try database.close()
            let outcome = await applyPendingRestoreOffMainActor(applicationSupportURL: root, databaseURL: databaseURL)
            guard case let .completed(results) = outcome else { Issue.record("Restore failed: \(outcome)")
                return
            }
            #expect(results.count == 1 && results.allSatisfy { $0.error == nil })
            let reopened = try AppDatabaseManager(path: databaseURL.path)
            defer { try? reopened.close() }
            try await reopened.dbQueue.read { db throws in
                let restored = try ArchitectureGoldenFixture.rows(in: db)
                for (table, rows) in protected {
                    #expect(restored[table] == rows, "Restore preserves \(table)")
                }
                #expect(try Row.fetchAll(db, sql: "PRAGMA foreign_key_check").isEmpty)
                #expect(try TextContentAccess.summary(meetingId: ArchitectureGoldenFixture.meetingID, in: db)?.title == "Golden summary")
                #expect(try String.fetchOne(
                    db,
                    sql: "SELECT text FROM transcript_segment_bodies WHERE segmentId = ?",
                    arguments: [ArchitectureGoldenFixture.sessionID]
                ) == "Golden transcript 日本語")
            }
        }

        private func verifyOriginalFiles(in root: URL) throws {
            let expected = try JSONDecoder().decode([String: String].self, from: Data(contentsOf: root.appending(path: "files.json")))
            for (path, digest) in expected {
                #expect(try ArchitectureGoldenFixture.fileDigest(at: root.appending(path: path), relativePath: path) == digest, "Preserve \(path)")
            }
        }
    }
#endif
