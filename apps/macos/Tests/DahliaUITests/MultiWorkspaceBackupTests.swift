import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB
@testable import DahliaAI
@testable import DahliaDomain
@testable import DahliaUI

#if canImport(Testing)
    import Testing

    struct MultiWorkspaceBackupTests {
        @Test
        func migrationKeepsExistingRowsAndArtifactsFollowTheirWorkspace() throws {
            let queue = try DatabaseQueue(configuration: AppDatabaseManager.configuration())
            try AppDatabaseManager.migrator.migrate(queue, upTo: "v73_agentTimers")
            let workspace = UUID.v7()
            let meeting = UUID.v7()
            try queue.write { db in
                try db.execute(
                    sql: "INSERT INTO workspaces (id, name, createdAt, lastOpenedAt) VALUES (?, 'Kept', ?, ?)",
                    arguments: [workspace, Date.now, Date.now]
                )
                try MeetingRecord(
                    id: meeting, workspaceId: workspace, projectId: nil, name: "Kept", status: .ready, duration: nil,
                    createdAt: .now, updatedAt: .now
                ).insert(db)
            }
            try AppDatabaseManager.migrator.migrate(queue)
            let artifact = UUID.v7()
            try queue.write { db in
                #expect(try MeetingRecord.fetchOne(db, key: meeting)?.name == "Kept")
                try ArtifactRecord(
                    id: artifact, workspaceId: workspace, kind: "slides", apiVersion: "slides/v1", title: "T", header: "{}",
                    revision: 1, createdAt: .now, updatedAt: .now
                ).insert(db)
                try ArtifactPageRecord(id: .v7(), artifactId: artifact, position: 0, body: "{}", revision: 1, updatedAt: .now).insert(db)
                try MeetingArtifactRecord(meetingId: meeting, artifactId: artifact, createdAt: .now).insert(db)
                #expect(try Row.fetchAll(db, sql: "PRAGMA foreign_key_check").isEmpty)
                #expect(try AppDatabaseManager.hasExpectedCurrentSchema(db))
                _ = try WorkspaceRecord.deleteOne(db, key: workspace)
                #expect(try ArtifactRecord.fetchCount(db) == 0 && ArtifactPageRecord.fetchCount(db) == 0 && MeetingArtifactRecord.fetchCount(db) == 0)
            }
        }

        @Test
        func newWorkspaceRestoreRewritesPageLinks() throws {
            let old = UUID.v7()
            let new = UUID.v7()
            let other = TypeID.encode(.v7(), as: .page)
            let body = #"{"body":[{"text":"[a](#\#(TypeID.encode(old, as: .page))) [b](#\#(other))","type":"text"}]}"#
            let rewritten = try WorkspaceBackupTransfer.remapPageLinks(body, pages: [old.databaseValue: new.databaseValue])
            #expect(rewritten.contains(TypeID.encode(new, as: .page)) && rewritten.contains(other))
            #expect(!rewritten.contains(TypeID.encode(old, as: .page)))
        }

        @Test
        func remappingPageLinksPreservesLiteralIDsAndExternalURLs() throws {
            let original = UUID.v7()
            let replacement = UUID.v7()
            let oldID = TypeID.encode(original, as: .page)
            let newID = TypeID.encode(replacement, as: .page)
            let text = "literal \(oldID) [external](https://example.com/pages/\(oldID)) `[code](#\(oldID))`"
            let page: JSONValue = .object([
                "title": .string(oldID),
                "body": .array([
                    .object(["type": .string("text"), "text": .string(text + " **[local](#\(oldID))** [unknown](#page_00000000000000000000000000)")]),
                    .object(["type": .string("code"), "text": .string("[example](#\(oldID))")]),
                    .object(["type": .string("stat"), "value": .string("1"), "label": .string("[literal](#\(oldID))")]),
                    .object(["type": .string("arrow"), "label": .string("**[arrow](#\(oldID))**")]),
                ]),
            ])
            #expect(LegacyPageLinks.pageLinks(in: page).sorted() == [oldID, oldID, "page_00000000000000000000000000"].sorted())
            let body = try String(decoding: JSONEncoder().encode(page), as: UTF8.self)
            let remapped = try WorkspaceBackupTransfer.remapPageLinks(body, pages: [original.databaseValue: replacement.databaseValue])
            let restored = try JSONDecoder().decode(JSONValue.self, from: Data(remapped.utf8))
            let elements = try #require(restored.objectValue?["body"]?.arrayValue)
            #expect(restored.objectValue?["title"] == .string(oldID))
            #expect(elements[0].objectValue?["text"] == .string(text + " **[local](#\(newID))** [unknown](#page_00000000000000000000000000)"))
            #expect(elements[1].objectValue?["text"] == .string("[example](#\(oldID))"))
            #expect(elements[2].objectValue?["label"] == .string("[literal](#\(oldID))"))
            #expect(elements[3].objectValue?["label"] == .string("**[arrow](#\(newID))**"))
        }

        @Test
        func remappingPageLinksIncludesNestedAreaContent() throws {
            let original = UUID.v7(), replacement = UUID.v7()
            let oldID = TypeID.encode(original, as: .page), newID = TypeID.encode(replacement, as: .page)
            let unknown = "page_00000000000000000000000000"
            let body = #"{"title":"Areas","pageLayout":"image-left","areas":{"image":[{"type":"stack","items":[{"type":"text","text":"[local](#\#(oldID)) [missing](#\#(unknown))"},{"type":"code","code":"[literal](#\#(oldID))"}]}]}}"#
            let page = try JSONDecoder().decode(JSONValue.self, from: Data(body.utf8))
            #expect(LegacyPageLinks.pageLinks(in: page).sorted() == [oldID, unknown].sorted())
            let remapped = try WorkspaceBackupTransfer.remapPageLinks(body, pages: [original.databaseValue: replacement.databaseValue])
            let restored = try JSONDecoder().decode(JSONValue.self, from: Data(remapped.utf8))
            #expect(LegacyPageLinks.pageLinks(in: restored).sorted() == [newID, unknown].sorted())
            let items = try #require(restored.objectValue?["areas"]?.objectValue?["image"]?.arrayValue?.first?.objectValue?["items"]?.arrayValue)
            #expect(items[1].objectValue?["code"] == .string("[literal](#\(oldID))"))
        }

        @Test
        func mixedRestorePreservesSkippedWorkspacesAndSharedTags() async throws {
            let fixture = try BatchAudioTestFixture(name: "MultiWorkspace", endedAt: .now, batchCompletedAt: .now)
            defer { fixture.removeFiles() }
            let second = try addWorkspace(to: fixture, name: "Same")
            let skipped = try addWorkspace(to: fixture, name: "Same")
            let other = try addWorkspace(to: fixture, name: "Excluded")
            try await fixture.database.dbQueue.write { db in
                try db.execute(sql: "INSERT INTO tags(name, colorHex, createdAt) VALUES ('Shared', '#000000', ?)", arguments: [fixture.now])
                let tagId = db.lastInsertedRowID
                for meetingId in [fixture.meeting.id, second.meeting.id] {
                    try db.execute(sql: "INSERT INTO meeting_tags(meetingId, tagId) VALUES (?, ?)", arguments: [meetingId, tagId])
                    try MeetingCanvasRecord(
                        meetingId: meetingId, body: #"{"apiVersion":"canvas/v1","blocks":[],"title":"Kept"}"#, revision: 3,
                        createdAt: fixture.now, updatedAt: fixture.now
                    ).insert(db)
                }
                // Each restored Workspace keeps its slides, pages, links between pages, and meeting links.
                for (workspaceId, meetingId) in [(fixture.meeting.workspaceId, fixture.meeting.id), (second.workspace.id, second.meeting.id)] {
                    let artifactId = UUID.v7()
                    let first = UUID.v7()
                    try ArtifactRecord(
                        id: artifactId, workspaceId: workspaceId, kind: "slides", apiVersion: "slides/v1", title: "Deck", header: "{}",
                        revision: 2, createdAt: fixture.now, updatedAt: fixture.now
                    ).insert(db)
                    try ArtifactPageRecord(id: first, artifactId: artifactId, position: 0, body: "{}", revision: 1, updatedAt: fixture.now).insert(db)
                    try ArtifactPageRecord(
                        id: .v7(), artifactId: artifactId, position: 1,
                        body: #"{"body":[{"text":"[back](#\#(TypeID.encode(first, as: .page)))","type":"text"}]}"#,
                        revision: 1, updatedAt: fixture.now
                    ).insert(db)
                    try MeetingArtifactRecord(meetingId: meetingId, artifactId: artifactId, createdAt: fixture.now).insert(db)
                }
            }
            // Chats are not in backups; an overwritten Workspace keeps the Threads that referenced its Projects in older versions.
            let chatProjectID = UUID.v7()
            try await fixture.database.dbQueue.write { db in
                try db.execute(
                    sql: "INSERT INTO projects(id, workspace_id, name, nameKey, createdAt, projectType) VALUES (?, ?, 'Chat', 'chat', ?, 'internal')",
                    arguments: [chatProjectID, fixture.meeting.workspaceId, fixture.now]
                )
                try db.execute(
                    sql: """
                    INSERT INTO chat_threads(id, accountID, projectID, title, createdAt, updatedAt)
                    VALUES ('00000000-0000-7000-8000-000000000001', 'local', ?, 'Linked', ?, ?)
                    """,
                    arguments: [chatProjectID, fixture.now, fixture.now]
                )
            }
            try ChatThreadStore(dbQueue: fixture.database.dbQueue)
                .appendItems(threadID: "00000000-0000-7000-8000-000000000001", items: [ChatHistoryCodec.user([.text("searchable")])])
            await BackgroundJobWorker(
                dbQueue: fixture.database.dataStore,
                screenshotAnalyzer: ScreenshotAnalysisService(runtime: TestPiRuntime { _ in TestPiTransport() }.service)
            ).drain()
            let service = BackupService(dbQueue: fixture.database.dbQueue, applicationSupportURL: fixture.testRootURL)
            let selected: Set<UUID> = [fixture.meeting.workspaceId, second.workspace.id, skipped.workspace.id]
            let generation = try await service.createGeneration(workspaceIds: selected)
            let metadata = try #require(generation.metadata)
            #expect(metadata.formatVersion == 5)
            #expect(Set(metadata.workspaces.map(\.id)) == selected)
            let backup = try DatabaseQueue(path: extractedBackupDatabase(generation.fileURL).path)
            try await backup.read { db throws in
                #expect(try WorkspaceRecord.fetchCount(db) == 3)
                #expect(try MeetingRecord.fetchCount(db) == 3)
                #expect(try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM tags") == 1)
                #expect(try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM meeting_tags") == 2)
                #expect(try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM provider_accounts") == 0)
                #expect(try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM sync_transactions") == 0)
            }
            try backup.close()
            let databaseURL = try makeLiveCopy(fixture)
            let freshID = UUID.v7()
            let requests = [
                WorkspaceBackupRestoreRequest(
                    sourceWorkspaceId: fixture.meeting.workspaceId,
                    targetWorkspaceId: fixture.meeting.workspaceId,
                    mode: .overwrite,
                    name: "Test"
                ),
                WorkspaceBackupRestoreRequest(sourceWorkspaceId: second.workspace.id, targetWorkspaceId: freshID, mode: .newWorkspace, name: "Same"),
            ]
            let marker = try await service.prepareRestore(from: generation, requests: requests)
            let decoded = try JSONDecoder.backupDecoder.decode(PendingDatabaseRestore.self, from: Data(contentsOf:
                BackupService.pendingRestoreURL(applicationSupportURL: fixture.testRootURL)))
            #expect(decoded == marker)
            let outcome = await applyPendingRestoreOffMainActor(applicationSupportURL: fixture.testRootURL, databaseURL: databaseURL)
            guard case let .completed(results) = outcome,
                  results.allSatisfy({ $0.error == nil }) else { Issue.record("Mixed restore failed: \(outcome)")
                return
            }
            let result = try AppDatabaseManager(path: databaseURL.path)
            let searchIndexer = BackgroundJobWorker(
                dbQueue: result.dbQueue,
                screenshotAnalyzer: ScreenshotAnalysisService(runtime: TestPiRuntime { _ in TestPiTransport() }.service)
            )
            try await result.dbQueue.read { db throws in
                #expect(try WorkspaceRecord.fetchCount(db) == 5)
                #expect(try MeetingRecord.fetchOne(db, key: fixture.meeting.id)?.name == fixture.meeting.name)
                #expect(try Int.fetchOne(db, sql: "SELECT count(*) FROM chat_threads WHERE title = 'Linked'") == 1)
                for meeting in [second.meeting, skipped.meeting, other.meeting] {
                    #expect(try MeetingRecord.fetchOne(db, key: meeting.id)?.name == "Changed")
                }
                let restored = try #require(try MeetingRecord.filter(Column("workspace_id") == freshID).fetchOne(db))
                #expect(restored.name == second.meeting.name)
                // A new Workspace gets new meeting IDs; its Canvas follows the restored meeting.
                for meetingId in [fixture.meeting.id, restored.id] {
                    #expect(try MeetingCanvasRecord.fetchOne(db, key: meetingId)?.revision == 3)
                }
                #expect(try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM tags") == 1)
                #expect(try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM meeting_tags") == 3)
                for (workspaceId, meetingId) in [(fixture.meeting.workspaceId, fixture.meeting.id), (freshID, restored.id)] {
                    let artifact = try #require(try ArtifactRecord.filter(Column("workspace_id") == workspaceId).fetchOne(db))
                    #expect(artifact.title == "Deck" && artifact.revision == 2)
                    #expect(try MeetingArtifactRecord.filter(Column("artifactId") == artifact.id).fetchAll(db).map(\.meetingId) == [meetingId])
                    let pages = try ArtifactPageRecord.filter(Column("artifactId") == artifact.id).order(Column("position")).fetchAll(db)
                    // The link in the second page names the first page's ID, also after a new Workspace gets new IDs.
                    #expect(pages.count == 2 && pages[1].body.contains(TypeID.encode(pages[0].id, as: .page)))
                }
            }
            await searchIndexer.drain()
            let indexed = try await result.dbQueue.read { db in
                try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM search_documents WHERE workspace_id = ?", arguments: [freshID]) ?? 0
            }
            #expect(indexed > 0)
            let indexedChats = try await result.dbQueue.read { db in
                try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM search_chat_documents") ?? 0
            }
            #expect(indexedChats == 2)
            try result.close()
            let safety = try #require(try await service.listGenerations().first { $0.metadata?.reason == .beforeRestore })
            #expect(safety.metadata?.workspaces.map(\.id) == [fixture.meeting.workspaceId])
            for _ in 0 ..< 2 {
                _ = try await service.prepareRestore(from: generation, requests: metadata.workspaces.map {
                    WorkspaceBackupRestoreRequest(sourceWorkspaceId: $0.id, targetWorkspaceId: .v7(), mode: .newWorkspace, name: "Same")
                })
                let repeated = await applyPendingRestoreOffMainActor(applicationSupportURL: fixture.testRootURL, databaseURL: databaseURL)
                guard case let .completed(results) = repeated,
                      results.allSatisfy({ $0.error == nil }) else { Issue.record("Repeated restore failed: \(repeated)")
                    return
                }
            }
            let repeatedResult = try AppDatabaseManager(path: databaseURL.path)
            defer { try? repeatedResult.close() }
            try await repeatedResult.dbQueue.read { db throws in
                #expect(try WorkspaceRecord.fetchCount(db) == 11)
                #expect(try MeetingRecord.fetchCount(db) == 11)
                try WorkspaceBackupTransfer.validateIntegrity(in: db)
            }
        }

        @Test(arguments: ["content", "missing", "safety"], [false, true])
        func failedWorkspaceRollsBackWhileOtherWorkspaceSucceeds(failure: String, failingFirst: Bool) async throws {
            let fixture = try BatchAudioTestFixture(name: "BatchFailure", endedAt: .now, batchCompletedAt: .now)
            defer { fixture.removeFiles() }
            let second = try addWorkspace(to: fixture, name: "Second")
            let service = BackupService(dbQueue: fixture.database.dbQueue, applicationSupportURL: fixture.testRootURL)
            let generation = try await service.createGeneration(workspaceIds: [fixture.meeting.workspaceId, second.workspace.id])
            if failure == "content" {
                try editBackupDatabase(generation.fileURL) { db in
                    let trigger = try String.fetchOne(db, sql: "SELECT sql FROM sqlite_master WHERE name = 'projects_validate_parent_insert'")!
                    try db.execute(sql: "DROP TRIGGER projects_validate_parent_insert")
                    try ProjectRecord(
                        id: .v7(),
                        workspaceId: second.workspace.id,
                        parentProjectId: .v7(),
                        name: "Orphan",
                        createdAt: fixture.now,
                        projectType: nil
                    ).insert(db)
                    try db.execute(sql: trigger)
                }

            }
            let successfulTarget = failure == "safety" ? UUID.v7() : fixture.meeting.workspaceId
            var requests = [
                WorkspaceBackupRestoreRequest(
                    sourceWorkspaceId: fixture.meeting.workspaceId,
                    targetWorkspaceId: successfulTarget,
                    mode: failure == "safety" ? .newWorkspace : .overwrite,
                    name: "Test"
                ),
                WorkspaceBackupRestoreRequest(
                    sourceWorkspaceId: second.workspace.id,
                    targetWorkspaceId: second.workspace.id,
                    mode: .overwrite,
                    name: "Second"
                ),
            ]
            if failingFirst { requests.reverse() }
            _ = try await service.prepareRestore(from: generation, requests: requests)
            let databaseURL = try makeLiveCopy(fixture)
            let live = try AppDatabaseManager(path: databaseURL.path)
            try await live.dbQueue.write { db in
                if failure == "missing" { _ = try WorkspaceRecord.deleteOne(db, key: second.workspace.id) }
            }
            try live.close()
            if failure == "safety" {
                let directory = fixture.testRootURL.appending(path: BackupService.backupDirectoryName)
                try FileManager.default.removeItem(at: directory)
                try Data("blocks safety backup".utf8).write(to: directory)
            }
            let outcome = await applyPendingRestoreOffMainActor(applicationSupportURL: fixture.testRootURL, databaseURL: databaseURL)
            guard case let .completed(results) = outcome else { Issue.record("Expected per-workspace results: \(outcome)")
                return
            }
            #expect(results.map(\.request) == requests)
            #expect(results.first { $0.request.targetWorkspaceId == successfulTarget }?.error == nil)
            #expect(results.first { $0.request.targetWorkspaceId == second.workspace.id }?.error != nil)
            let result = try AppDatabaseManager(path: databaseURL.path)
            defer { try? result.close() }
            try await result.dbQueue.read { db throws in
                #expect(try MeetingRecord.filter(Column("workspace_id") == successfulTarget).fetchOne(db)?.name == fixture.meeting.name)
                #expect(try MeetingRecord.fetchOne(db, key: second.meeting.id)?.name == (failure == "missing" ? nil : "Changed"))
                let expectedWorkspaceCount = switch failure {
                case "missing": 1
                case "safety": 3
                default: 2
                }
                #expect(try WorkspaceRecord.fetchCount(db) == expectedWorkspaceCount)
                #expect(try ProjectRecord.filter(Column("workspace_id") == second.workspace.id).fetchCount(db) == 0)
                try WorkspaceBackupTransfer.validateIntegrity(in: db)
            }
            if failure == "content" {
                let safety = try await service.listGenerations().filter { $0.metadata?.reason == .beforeRestore }
                #expect(safety.count == 2)
                #expect(Set(safety.flatMap { $0.metadata?.workspaces.map(\.id) ?? [] }) == [fixture.meeting.workspaceId, second.workspace.id])
            }
        }

        @Test
        func emptyDuplicateAndInvalidSelectionsCannotPublish() async throws {
            let fixture = try BatchAudioTestFixture(name: "InvalidSelection", endedAt: .now, batchCompletedAt: .now)
            defer { fixture.removeFiles() }
            let service = BackupService(dbQueue: fixture.database.dbQueue, applicationSupportURL: fixture.testRootURL)
            await #expect(throws: BackupServiceError.invalidBackup) { try await service.createGeneration(workspaceIds: []) }
            await #expect(throws: BackupServiceError.invalidBackup) {
                try await service.createGeneration(workspaceIds: [fixture.meeting.workspaceId, .v7()])
            }
            #expect(try await service.listGenerations().isEmpty)
            let generation = try await service.createGeneration(workspaceIds: [fixture.meeting.workspaceId])
            let request = WorkspaceBackupRestoreRequest(
                sourceWorkspaceId: fixture.meeting.workspaceId,
                targetWorkspaceId: .v7(),
                mode: .newWorkspace,
                name: "New"
            )
            for requests in [[], [request, request]] {
                await #expect(throws: BackupServiceError.invalidBackup) { try await service.prepareRestore(from: generation, requests: requests) }
            }
            let unknown = WorkspaceBackupRestoreRequest(sourceWorkspaceId: .v7(), targetWorkspaceId: .v7(), mode: .newWorkspace, name: "Unknown")
            await #expect(throws: BackupServiceError.invalidBackup) { try await service.prepareRestore(from: generation, requests: [unknown]) }
            #expect(!FileManager.default.fileExists(atPath: BackupService.pendingRestoreURL(applicationSupportURL: fixture.testRootURL).path))
            try editBackupDatabase(generation.fileURL) { db in
                try db.execute(sql: "UPDATE dahlia_backup_metadata SET workspacesJSON = ?", arguments: ["[]"])
            }

            await #expect(throws: BackupServiceError.invalidBackup) { try await service.importGeneration(from: generation.fileURL) }
        }

        @Test
        func restoreResultsIdentifySameNameSourceWorkspaces() throws {
            let targetId = try #require(UUID(uuidString: "019A0000-0000-7000-8000-000033333333"))
            for suffix in ["11111111", "22222222"] {
                let sourceId = try #require(UUID(uuidString: "019A0000-0000-7000-8000-0000\(suffix)"))
                let request = WorkspaceBackupRestoreRequest(
                    sourceWorkspaceId: sourceId,
                    targetWorkspaceId: targetId,
                    mode: .newWorkspace,
                    name: "Same"
                )
                for error in [nil, "Failure"] as [String?] {
                    let message = WorkspaceBackupRestoreResult(request: request, error: error).localizedMessage
                    #expect(message.contains(suffix))
                    #expect(!message.contains("33333333"))
                }
            }
        }

        private func addWorkspace(to fixture: BatchAudioTestFixture, name: String) throws -> (workspace: WorkspaceRecord, meeting: MeetingRecord) {
            let workspace = WorkspaceRecord(id: .v7(), path: nil, name: name, createdAt: fixture.now, lastOpenedAt: fixture.now)
            var meeting = fixture.meeting
            meeting.id = .v7()
            meeting.workspaceId = workspace.id
            meeting.name = name
            try fixture.database.dbQueue.write { db in
                try workspace.insert(db)
                try meeting.insert(db)
            }
            return (workspace, meeting)
        }

        private func makeLiveCopy(_ fixture: BatchAudioTestFixture) throws -> URL {
            let url = fixture.testRootURL.appending(path: "live.sqlite")
            let live = try AppDatabaseManager(path: url.path, usesDatabasePool: true)
            try fixture.database.dbQueue.reader.backup(to: live.dbQueue.writer)
            try live.dbQueue.write { try $0.execute(sql: "UPDATE meetings SET name = 'Changed'") }
            try live.close()
            return url
        }
    }

    @MainActor
    struct MultiWorkspaceBackupSettingsTests {
        @Test
        func settingsKeepsExplicitSelectionAndRequiresPerWorkspaceRestoreChoice() async throws {
            let fixture = try BatchAudioTestFixture(name: "MultiSettings", endedAt: .now, batchCompletedAt: .now)
            defer { fixture.removeFiles() }
            let second = WorkspaceRecord(id: .v7(), path: nil, name: "Second", createdAt: fixture.now, lastOpenedAt: fixture.now)
            try await fixture.database.dbQueue.write { db in try second.insert(db) }
            let model = BackupSettingsViewModel(dbQueue: fixture.database.dataStore, applicationSupportURL: fixture.testRootURL)
            model.selectedWorkspaceIds = [fixture.meeting.workspaceId, second.id]
            await model.refresh()
            await model.createBackup()
            let generation = try #require(model.generations.first)
            let metadata = try #require(generation.metadata)
            #expect(metadata.workspaces.count == 2)
            model.selectedWorkspaceIds.removeAll()
            await model.refresh()
            #expect(model.selectedWorkspaceIds.isEmpty)
            await model.beginRestore(generation, transferCopy: false, revision: model.restoreRevision)
            #expect(model.restoreSelections.allSatisfy { $0.mode == nil })
            #expect(!model.canRestore)
            model.restoreSelections[0].mode = .overwrite
            model.restoreSelections[1].mode = .newWorkspace
            #expect(model.canRestore)
            model.restoreSelections[1].name = " "
            #expect(!model.canRestore)
            model.restoreSelections[1].name = "Restored"
            #expect(model.canRestore)
            model.restoreSelections[0].mode = nil
            #expect(model.canRestore)
        }
    }
#endif
