import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB
@testable import Dahlia
@testable import DahliaDomain
@testable import DahliaUI

#if canImport(Testing)
    import Testing

    @MainActor
    struct SummaryHistoryTests {
        @Test
        func migrationPreservesExistingSummaryAndMetadata() async throws {
            let queue = try DatabaseQueue(configuration: AppDatabaseManager.configuration())
            let prior = "v60_meetingDisplayIndexes"
            try AppDatabaseManager.schemaMigrator(for: prior).migrate(queue, upTo: prior)
            let meetingID = try seed(queue)
            let original = try document("Original", model: "old-model").databaseJSONString()
            let date = Date(timeIntervalSince1970: 1_700_000_000)
            try await queue.write { db in
                try SummaryContent(meetingId: meetingID, title: "Original", document: original, createdAt: date).insert(db)
            }
            try AppDatabaseManager.migrator.migrate(queue)
            let page = try await SummaryHistoryStore(database: queue).page(meetingID: meetingID)
            #expect(page.items.map(\.version) == [1])
            #expect(page.currentVersion == 1)
            #expect(page.items.first?.savedAt == date)
            #expect(page.items.first?.metadata?.request.model == "old-model")
            let loaded = try await SummaryHistoryStore(database: queue).document(meetingID: meetingID, version: 1)
            #expect(try loaded.databaseJSONString() == original)
            #expect(try await queue.read { try SummaryContent.fetchOne($0, key: meetingID)?.document } == original)
        }

        @Test
        func everyWriterRetainsVersionsWithoutDuplicatingReplays() async throws {
            let manager = try AppDatabaseManager(path: ":memory:")
            let queue = manager.dbQueue
            let meetingID = try seed(queue)
            let repository = queue
            try MeetingWriteStore(database: repository).applyGeneratedSummary(
                toMeetingId: meetingID,
                document: document("First", model: "first-model"),
                tags: []
            )
            try MeetingWriteStore(database: repository).applyGeneratedSummary(
                toMeetingId: meetingID,
                document: document("Second", model: "second-model"),
                tags: []
            )
            let second = try #require(try MeetingReadStore(database: repository).fetchSummary(forMeetingId: meetingID))
            try MeetingWriteStore(database: repository).upsertSummary(second)
            let corrected = try document("Corrected", model: nil).databaseJSONString()
            // The standalone MCP helper updates the body directly, outside SummaryContent.save.
            try await queue.write { db in
                try db.execute(sql: "UPDATE summary_bodies SET document = ? WHERE meetingId = ?", arguments: [corrected, meetingID])
            }
            let service = SummaryHistoryStore(database: queue)
            let page = try await service.page(meetingID: meetingID)
            #expect(page.items.map(\.version) == [3, 2, 1])
            #expect(page.items.map(\.title) == ["Corrected", "Second", "First"])
            #expect(page.items.map { $0.metadata?.request.model } == [nil, "second-model", "first-model"])
            #expect(try await service.document(meetingID: meetingID, version: 1).title == "First")
            #expect(try await queue.read { try SummaryContent.fetchOne($0, key: meetingID)?.document } == corrected)
            let history = SummaryHistoryModel()
            await history.load(meetingID: meetingID, store: SummaryHistoryStore(database: queue))
            history.selectedVersion = 1
            await history.select(meetingID: meetingID, store: SummaryHistoryStore(database: queue))
            #expect(history.document?.title == "First")
            history.selectedVersion = 2
            #expect(history.document == nil)
            await history.select(meetingID: meetingID, store: SummaryHistoryStore(database: queue))
            #expect(history.document?.title == "Second")
            history.selectedVersion = nil
            #expect(history.document == nil)
            try await queue.write { db in
                try db.execute(sql: "DELETE FROM meetings WHERE id = ?", arguments: [meetingID])
                #expect(try Int.fetchOne(db, sql: "SELECT count(*) FROM summary_versions") == 0)
            }
        }

        @Test
        func paginationAndRollbackKeepDurableHistory() async throws {
            let manager = try AppDatabaseManager(path: ":memory:")
            let queue = manager.dbQueue
            let meetingID = try seed(queue)
            try await queue.write { db in
                for version in 1 ... 23 {
                    try SummaryContent(
                        meetingId: meetingID,
                        title: "v\(version)",
                        document: document("v\(version)", model: nil).databaseJSONString(),
                        createdAt: .now
                    ).save(db)
                }
            }
            struct Rollback: Error {}
            do {
                try await queue.write { db in
                    try db.execute(sql: "UPDATE summary_bodies SET document = '{}' WHERE meetingId = ?", arguments: [meetingID])
                    throw Rollback()
                }
            } catch is Rollback {}
            let service = SummaryHistoryStore(database: queue)
            let first = try await service.page(meetingID: meetingID)
            let next = try await service.page(meetingID: meetingID, before: first.nextCursor)
            #expect(first.items.map(\.version) == Array((4 ... 23).reversed()))
            #expect(next.items.map(\.version) == [3, 2, 1])
            #expect(next.nextCursor == nil)
        }

        @Test
        func promotionPreservesHistoryAndMetadataAndCanBeReversed() async throws {
            let queue = try AppDatabaseManager(path: ":memory:").dbQueue
            let meetingID = try seed(queue)
            let original = document("First", model: "first-model")
            let current = document("Second", model: "second-model")
            let createdAt = Date(timeIntervalSince1970: 1_700_000_000)
            try await queue.write { db in
                try SummaryContent(meetingId: meetingID, title: original.title, document: original.databaseJSONString(), createdAt: createdAt)
                    .save(db)
                try SummaryContent(meetingId: meetingID, title: current.title, document: current.databaseJSONString(), createdAt: createdAt).save(db)
                try SummaryExportRecord.setURL("vault://Summary.md", meetingId: meetingID, type: .workspace, in: db)
            }
            let history = SummaryHistoryModel()
            history.selectedVersion = 1
            await history.select(meetingID: meetingID, store: SummaryHistoryStore(database: queue))
            let promoted = await history.promote(meetingID: meetingID, store: SummaryHistoryStore(database: queue))
            #expect(promoted == original)
            #expect(history.selectedVersion == nil)
            #expect(!history.isPromoting)
            #expect(history.error == nil)
            let service = SummaryHistoryStore(database: queue)
            // Promotion moves the current marker instead of recording the same body again.
            let page = try await service.page(meetingID: meetingID)
            #expect(page.items.map(\.version) == [2, 1])
            #expect(page.currentVersion == 1)
            #expect(history.currentVersion == 1)
            await history.load(meetingID: meetingID, store: SummaryHistoryStore(database: queue))
            #expect(history.currentVersion == 1)
            #expect(try await service.document(meetingID: meetingID, version: 2) == current)
            try await queue.read { db in
                let summary = try #require(try SummaryContent.fetchOne(db, key: meetingID))
                #expect(try summary.loadDocument() == original)
                #expect(summary.title == "First")
                #expect(summary.createdAt == createdAt)
                #expect(try MeetingRecord.fetchOne(db, key: meetingID)?.name == "History")
                #expect(try SummaryExportRecord.filter(Column("meetingId") == meetingID).fetchCount(db) == 0)
                #expect(try Int.fetchOne(db, sql: "SELECT count(*) FROM sync_operations") == 0)
            }
            try await service.promote(meetingID: meetingID, version: 2)
            #expect(try await queue.read { try SummaryContent.fetchOne($0, key: meetingID)?.loadDocument() } == current)
            // A later edit becomes a new version even when promotion left an older version current.
            try await service.promote(meetingID: meetingID, version: 1)
            let edited = try document("Edited", model: nil).databaseJSONString()
            try await queue.write { db in
                try db.execute(sql: "UPDATE summary_bodies SET document = ? WHERE meetingId = ?", arguments: [edited, meetingID])
            }
            let afterEdit = try await service.page(meetingID: meetingID)
            #expect(afterEdit.items.map(\.version) == [3, 2, 1])
            #expect(afterEdit.currentVersion == 3)
            try await service.promote(meetingID: meetingID, version: 2)
            let reversed = try await service.page(meetingID: meetingID)
            #expect(reversed.items.map(\.version) == [3, 2, 1])
            #expect(reversed.currentVersion == 2)
        }

        @Test
        func onlyARequestedHistoryPageReportsItsFailure() async throws {
            let queue = try AppDatabaseManager(path: ":memory:").dbQueue
            let meetingID = try seed(queue)
            try await queue.write { try $0.execute(sql: "ALTER TABLE summary_versions RENAME TO unavailable_versions") }
            let history = SummaryHistoryModel()
            await history.load(meetingID: meetingID, store: SummaryHistoryStore(database: queue))
            #expect(history.error == nil)
            #expect(history.isUnavailable)
            #expect(!history.isLoading)
            await history.load(meetingID: meetingID, store: SummaryHistoryStore(database: queue), more: true)
            #expect(history.error != nil)
            // Retrying the first page after the source recovers clears the unavailable state.
            try await queue.write { try $0.execute(sql: "ALTER TABLE unavailable_versions RENAME TO summary_versions") }
            await history.load(meetingID: meetingID, store: SummaryHistoryStore(database: queue))
            #expect(!history.isUnavailable)
            #expect(history.error == nil)
        }

        @Test
        func promotionIsRejectedWhenTheWorkspaceHasAFolder() async throws {
            let queue = try AppDatabaseManager(path: ":memory:").dbQueue
            let meetingID = try seed(queue)
            let current = try document("Current", model: "current-model").databaseJSONString()
            try await queue.write { db in
                try SummaryContent(
                    meetingId: meetingID, title: "Original", document: document("Original", model: nil).databaseJSONString(), createdAt: .now
                ).save(db)
                try SummaryContent(meetingId: meetingID, title: "Current", document: current, createdAt: .now).save(db)
                try db.execute(sql: "UPDATE workspaces SET path = ?", arguments: [FileManager.default.temporaryDirectory.path])
                try SummaryExportRecord.setURL("vault://Current.md", meetingId: meetingID, type: .workspace, in: db)
            }
            await #expect(throws: TextContentError.changed) {
                try await SummaryHistoryStore(database: queue).promote(meetingID: meetingID, version: 1)
            }
            let page = try await SummaryHistoryStore(database: queue).page(meetingID: meetingID)
            #expect(page.items.map(\.version) == [2, 1])
            #expect(page.currentVersion == 2)
            try await queue.read { db throws in
                #expect(try SummaryContent.fetchOne(db, key: meetingID)?.document == current)
                #expect(try SummaryExportRecord.fetchOne(meetingId: meetingID, type: .workspace, in: db) != nil)
            }
        }

        @Test
        func promotionRejectsMissingCurrentAndKeepsFailedSelection() async throws {
            let queue = try AppDatabaseManager(path: ":memory:").dbQueue
            let meetingID = try seed(queue)
            let old = try document("Old", model: "old").databaseJSONString()
            let latest = try document("Latest", model: "latest").databaseJSONString()
            try await queue.write { db in
                try SummaryContent(meetingId: meetingID, title: "Old", document: old, createdAt: .now).save(db)
                try SummaryContent(meetingId: meetingID, title: "Latest", document: latest, createdAt: .now).save(db)
            }
            #expect(try await queue.read { try SummaryContent.fetchOne($0, key: meetingID)?.document } == latest)
            let history = SummaryHistoryModel()
            history.selectedVersion = 1
            await history.select(meetingID: meetingID, store: SummaryHistoryStore(database: queue))
            try await queue.write { db in
                try db.execute(sql: "DELETE FROM summaries WHERE meetingId = ?", arguments: [meetingID])
            }
            #expect(await history.promote(meetingID: meetingID, store: SummaryHistoryStore(database: queue)) == nil)
            #expect(history.selectedVersion == 1)
            #expect(history.document?.title == "Old")
            #expect(history.error != nil)
            #expect(!history.isPromoting)
            #expect(try await queue.read { try SummaryContent.fetchOne($0, key: meetingID) } == nil)
        }

        private nonisolated func document(_ title: String, model: String?) -> SummaryDocument {
            SummaryDocument(title: title, sections: [], metadata: model.map {
                SummaryMetadata(
                    generatedBy: "local_codex",
                    inputTypes: ["transcript"],
                    detailLevel: "high",
                    outputLanguage: "ja",
                    request: .init(model: $0, reasoning: .init(effort: "high"))
                )
            })
        }

        private func seed(_ queue: any WriteDatabase) throws -> UUID {
            try queue.write { db in
                let workspace = WorkspaceRecord(id: .v7(), path: nil, name: "History", createdAt: .now, lastOpenedAt: .now)
                try workspace.insert(db)
                let meeting = MeetingRecord(id: .v7(), workspaceId: workspace.id, projectId: nil, name: "History", createdAt: .now, updatedAt: .now)
                try meeting.insert(db)
                return meeting.id
            }
        }
    }
#endif
