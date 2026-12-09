import DahliaStorage
import Foundation
import GRDB
@testable import DahliaAI
@testable import DahliaDomain
@testable import DahliaFoundation
@testable import DahliaUI

#if canImport(Testing)
    import Testing

    @MainActor
    // swiftlint:disable:next type_body_length
    struct SearchIndexTests {
        @Test
        func migrationCreatesProjectionWithoutSegmentQueue() throws {
            let database = try AppDatabaseManager(path: ":memory:")
            let workspace = Self.makeWorkspace()
            let meeting = Self.makeMeeting(workspaceID: workspace.id)
            try database.dbQueue.write { db in
                try workspace.insert(db)
                try meeting.insert(db)
                for index in 0 ..< 3 {
                    try Self.makeSegment(
                        meetingID: meeting.id,
                        text: "segment \(index)",
                        offset: TimeInterval(index)
                    ).insert(db)
                }
            }

            let snapshot = try database.dbQueue.read { db in
                try (
                    db.tableExists("search_documents"),
                    db.tableExists("search_documents_fts"),
                    Int.fetchOne(
                        db,
                        sql: """
                        SELECT COUNT(*) FROM jobs_background
                        WHERE indexKind = 'fts' AND targetKind = 'segment'
                        """
                    ) ?? 0,
                    String.fetchOne(
                        db,
                        sql: "SELECT sql FROM sqlite_master WHERE name = 'search_documents_fts'"
                    )
                )
            }

            #expect(snapshot.0)
            #expect(snapshot.1)
            #expect(snapshot.2 == 0)
            #expect(snapshot.3?.contains("detail=full") == true)
            #expect(snapshot.3?.contains("contentless_delete=1") == true)
            #expect(snapshot.3?.contains("summary") == true)
            #expect(snapshot.3?.contains("ocr") == true)
            #expect(snapshot.3?.contains("transcript") == false)
        }

        @Test
        func fullDetailPreservesBM25TermFrequency() throws {
            let database = try AppDatabaseManager(path: ":memory:")
            let workspace = Self.makeWorkspace()
            try database.dbQueue.write { db in
                try workspace.insert(db)
                for title in ["検索", "検索 検索 検索"] {
                    let id = UUID.v7()
                    try upsertDocument(
                        SearchDocumentProjection(
                            kind: "project",
                            sourceID: id,
                            workspaceID: workspace.id,
                            meetingID: nil,
                            projectID: id,
                            fields: SearchDocumentFields(
                                title: title,
                                description: "",
                                calendar: "",
                                tags: "",
                                projectPath: ""
                            )
                        ),
                        generation: 1,
                        in: db
                    )
                }
                let scores = try Double.fetchAll(
                    db,
                    sql: "SELECT bm25(search_documents_fts) FROM search_documents_fts WHERE search_documents_fts MATCH '検索'"
                )
                #expect(Set(scores).count == 2)
            }
        }

        @Test
        func transcriptSegmentsAreNotIndexedSearchedOrRequeued() async throws {
            let database = try AppDatabaseManager(path: ":memory:")
            let searchIndexer = BackgroundJobWorker(
                dbQueue: database.dataStore,
                screenshotAnalyzer: ScreenshotAnalysisService(runtime: TestPiRuntime { _ in TestPiTransport() }.service)
            )
            let workspace = Self.makeWorkspace()
            let meeting = Self.makeMeeting(workspaceID: workspace.id)
            let translatedSegment = Self.makeSegment(
                meetingID: meeting.id,
                text: "原文だけの検索語",
                translatedText: "翻訳された品質保証",
                offset: 30
            )
            try await database.dbQueue.write { db in
                try workspace.insert(db)
                try meeting.insert(db)
                try Self.makeSegment(meetingID: meeting.id, text: "検索について話します", offset: 10).insert(db)
                try Self.makeSegment(meetingID: meeting.id, text: "精度を改善します", offset: 20).insert(db)
                try translatedSegment.insert(db)
                try Self.makeSegment(
                    meetingID: meeting.id,
                    text: "未確定だけの秘密語",
                    offset: 40,
                    isConfirmed: false
                ).insert(db)
            }

            await searchIndexer.drain()
            for query in ["検索精度", "品質保証", "原文検索語"] {
                let page = try await SearchQueryService.searchMeetingSidebarPage(
                    workspaceId: workspace.id,
                    query: query,
                    limit: 20,
                    dbQueue: database.dbQueue
                )
                #expect(page.items.isEmpty)
            }
            let segmentDocumentCount = try await database.dbQueue.read { db in
                try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM search_documents WHERE kind = 'segment'") ?? -1
            }

            #expect(segmentDocumentCount == 0)

            try await database.dbQueue.write { db in
                try db.execute(
                    sql: "UPDATE transcript_segments SET translatedText = ? WHERE id = ?",
                    arguments: ["更新後の翻訳", translatedSegment.id]
                )
            }
            let queued = try await database.dbQueue.read { db in
                try Int.fetchOne(
                    db,
                    sql: """
                    SELECT COUNT(*) FROM jobs_background
                    WHERE indexKind = 'fts' AND targetKind = 'segment' AND targetKey = ?
                    """,
                    arguments: [translatedSegment.id]
                ) ?? -1
            }
            #expect(queued == 0)
        }

        @Test
        func summaryBodyIsIndexedUpdatedAndDeleted() async throws {
            let database = try AppDatabaseManager(path: ":memory:")
            let searchIndexer = BackgroundJobWorker(
                dbQueue: database.dataStore,
                screenshotAnalyzer: ScreenshotAnalysisService(runtime: TestPiRuntime { _ in TestPiTransport() }.service)
            )
            let workspace = Self.makeWorkspace()
            let meeting = Self.makeMeeting(workspaceID: workspace.id)
            try await database.dbQueue.write { db in
                try workspace.insert(db)
                try meeting.insert(db)
                try SummaryContent(
                    meetingId: meeting.id,
                    title: "Excluded summary title",
                    document: Self.summaryDocument(body: "要約固有語を記録").databaseJSONString(),
                    createdAt: .now
                ).insert(db)
            }
            await searchIndexer.drain()

            let advanced = try await SearchQueryService.searchMeetingSidebarPage(
                workspaceId: workspace.id,
                query: "要約固有語",
                limit: 20,
                dbQueue: database.dbQueue
            )
            #expect(advanced.items.map(\.id) == [meeting.id])
            #expect(advanced.items.first?.searchMatchContext?.kind == .summary)

            try await database.dbQueue.write { db in
                try db.execute(
                    sql: "UPDATE summary_bodies SET document = ? WHERE meetingId = ?",
                    arguments: [Self.summaryDocument(body: "更新後要約語を記録").databaseJSONString(), meeting.id]
                )
            }
            await searchIndexer.drain()
            let oldResult = try await SearchQueryService.searchMeetingSidebarPage(
                workspaceId: workspace.id,
                query: "要約固有語",
                limit: 20,
                dbQueue: database.dbQueue
            )
            let updatedResult = try await SearchQueryService.searchMeetingSidebarPage(
                workspaceId: workspace.id,
                query: "更新後要約語",
                limit: 20,
                dbQueue: database.dbQueue
            )
            #expect(oldResult.items.isEmpty)
            #expect(updatedResult.items.map(\.id) == [meeting.id])

            try await database.dbQueue.write { db in
                _ = try SummaryRecord.deleteOne(db, key: meeting.id)
            }
            await searchIndexer.drain()
            let deletedResult = try await SearchQueryService.searchMeetingSidebarPage(
                workspaceId: workspace.id,
                query: "更新後要約語",
                limit: 20,
                dbQueue: database.dbQueue
            )
            #expect(deletedResult.items.isEmpty)
        }

        @Test
        func invalidSummaryDocumentDoesNotFailMetadataIndexing() async throws {
            let database = try AppDatabaseManager(path: ":memory:")
            let searchIndexer = BackgroundJobWorker(
                dbQueue: database.dataStore,
                screenshotAnalyzer: ScreenshotAnalysisService(runtime: TestPiRuntime { _ in TestPiTransport() }.service)
            )
            let workspace = Self.makeWorkspace()
            let meeting = {
                var value = Self.makeMeeting(workspaceID: workspace.id)
                value.name = "壊れても検索可能"
                return value
            }()
            try await database.dbQueue.write { db in
                try workspace.insert(db)
                try meeting.insert(db)
                try SummaryContent(meetingId: meeting.id, title: "Invalid", document: "{}", createdAt: .now).insert(db)
            }

            await searchIndexer.drain()

            let phase = try await database.dbQueue.read { db in
                try String.fetchOne(db, sql: "SELECT phase FROM search_index_state WHERE indexKind = 'fts'")
            }
            let result = try await SearchQueryService.searchMeetingSidebarPage(
                workspaceId: workspace.id,
                query: "検索可能",
                limit: 20,
                dbQueue: database.dbQueue
            )
            #expect(phase == "ready")
            #expect(result.items.map(\.id) == [meeting.id])
        }

        @Test
        func rareTermNarrowsACommonTermBeforeTheSearchDeadline() async throws {
            let database = try AppDatabaseManager(path: ":memory:")
            let workspace = Self.makeWorkspace()
            let targetID = UUID.v7()
            try await database.dbQueue.write { db in
                try workspace.insert(db)
                for index in 0 ... 2000 {
                    var meeting = Self.makeMeeting(workspaceID: workspace.id)
                    meeting.id = index == 0 ? targetID : .v7()
                    meeting.name = index == 0 ? "会議 固有顧客名" : "会議"
                    try meeting.insert(db)
                    try upsertDocument(
                        SearchDocumentProjection(
                            kind: "meeting",
                            sourceID: meeting.id,
                            workspaceID: workspace.id,
                            meetingID: meeting.id,
                            projectID: nil,
                            fields: SearchDocumentFields(
                                title: meeting.name,
                                description: "",
                                calendar: "",
                                tags: "",
                                projectPath: ""
                            )
                        ),
                        generation: 1,
                        in: db
                    )
                }
                try db.execute(sql: "DELETE FROM jobs_background")
                try db.execute(sql: "UPDATE search_index_state SET phase = 'ready' WHERE indexKind = 'fts'")
            }

            let page = try await SearchQueryService.searchMeetingSidebarPage(
                workspaceId: workspace.id,
                query: "会議 固有顧客名",
                limit: 20,
                dbQueue: database.dbQueue
            )

            #expect(page.items.map(\.id) == [targetID])
        }

        @Test
        func projectSearchBoundsCommonMatchesAndRetainsTheRareResult() async throws {
            let database = try AppDatabaseManager(path: ":memory:")
            let workspace = Self.makeWorkspace()
            let targetID = UUID.v7()
            try await database.dbQueue.write { db in
                try workspace.insert(db)
                for index in 0 ... 2000 {
                    let projectID = index == 0 ? targetID : UUID.v7()
                    let title = index == 0 ? "会議 固有顧客名" : "会議"
                    try upsertDocument(
                        SearchDocumentProjection(
                            kind: "project",
                            sourceID: projectID,
                            workspaceID: workspace.id,
                            meetingID: nil,
                            projectID: projectID,
                            fields: SearchDocumentFields(
                                title: title,
                                description: "",
                                calendar: "",
                                tags: "",
                                projectPath: title
                            )
                        ),
                        generation: 1,
                        in: db
                    )
                }
                try db.execute(sql: "DELETE FROM jobs_background")
                try db.execute(sql: "UPDATE search_index_state SET phase = 'ready' WHERE indexKind = 'fts'")
            }

            let common = try await SearchQueryService.searchProjectIDs(
                workspaceID: workspace.id,
                query: "会議",
                limit: 20,
                dbQueue: database.dbQueue
            )
            let narrowed = try await SearchQueryService.searchProjectIDs(
                workspaceID: workspace.id,
                query: "会議 固有顧客名",
                limit: 20,
                dbQueue: database.dbQueue
            )

            #expect(common.count == 20)
            #expect(narrowed == [targetID])
        }

        @Test
        func deletingMeetingRemovesItsRegistryAndFTSRows() async throws {
            let database = try AppDatabaseManager(path: ":memory:")
            let searchIndexer = BackgroundJobWorker(
                dbQueue: database.dataStore,
                screenshotAnalyzer: ScreenshotAnalysisService(runtime: TestPiRuntime { _ in TestPiTransport() }.service)
            )
            let workspace = Self.makeWorkspace()
            let meeting = Self.makeMeeting(workspaceID: workspace.id)
            try await database.dbQueue.write { db in
                try workspace.insert(db)
                try meeting.insert(db)
                try Self.makeSegment(meetingID: meeting.id, text: "削除対象の本文", offset: 10).insert(db)
            }
            await searchIndexer.drain()

            try await database.dbQueue.write { db in
                _ = try MeetingRecord.deleteOne(db, key: meeting.id)
            }
            await searchIndexer.drain()

            let counts = try await database.dbQueue.read { db in
                try (
                    Int.fetchOne(
                        db,
                        sql: "SELECT COUNT(*) FROM search_documents WHERE meetingId = ?",
                        arguments: [meeting.id]
                    ) ?? -1,
                    Int.fetchOne(db, sql: "SELECT COUNT(*) FROM search_documents_fts") ?? -1
                )
            }
            #expect(counts.0 == 0)
            #expect(counts.1 == 0)
        }

        @Test
        func failedIndexStillDrainsDeletionJobs() async throws {
            let database = try AppDatabaseManager(path: ":memory:")
            let searchIndexer = BackgroundJobWorker(
                dbQueue: database.dataStore,
                screenshotAnalyzer: ScreenshotAnalysisService(runtime: TestPiRuntime { _ in TestPiTransport() }.service)
            )
            let workspace = Self.makeWorkspace()
            let meeting = Self.makeMeeting(workspaceID: workspace.id)
            try await database.dbQueue.write { db in
                try workspace.insert(db)
                try meeting.insert(db)
                try Self.makeSegment(meetingID: meeting.id, text: "失敗後に消す本文", offset: 10).insert(db)
            }
            await searchIndexer.drain()

            try await database.dbQueue.write { db in
                try db.execute(sql: "UPDATE search_index_state SET phase = 'failed' WHERE indexKind = 'fts'")
                _ = try MeetingRecord.deleteOne(db, key: meeting.id)
            }
            await searchIndexer.drain()

            let snapshot = try await database.dbQueue.read { db in
                try (
                    String.fetchOne(db, sql: "SELECT phase FROM search_index_state WHERE indexKind = 'fts'"),
                    Int.fetchOne(
                        db,
                        sql: "SELECT COUNT(*) FROM search_documents WHERE meetingId = ?",
                        arguments: [meeting.id]
                    ) ?? -1,
                    Int.fetchOne(db, sql: "SELECT COUNT(*) FROM search_documents_fts") ?? -1
                )
            }
            #expect(snapshot.0 == "failed")
            #expect(snapshot.1 == 0)
            #expect(snapshot.2 == 0)
        }

        @Test
        func deletingWorkspaceRemovesEveryProjectedDocument() async throws {
            let database = try AppDatabaseManager(path: ":memory:")
            let searchIndexer = BackgroundJobWorker(
                dbQueue: database.dataStore,
                screenshotAnalyzer: ScreenshotAnalysisService(runtime: TestPiRuntime { _ in TestPiTransport() }.service)
            )
            let workspace = Self.makeWorkspace()
            let project = ProjectRecord(
                id: .v7(),
                workspaceId: workspace.id,
                path: "削除対象プロジェクト",
                createdAt: .now
            )
            var configuredMeeting = Self.makeMeeting(workspaceID: workspace.id)
            configuredMeeting.projectId = project.id
            let meeting = configuredMeeting
            let segment = Self.makeSegment(meetingID: meeting.id, text: "削除対象の発話", offset: 10)
            try await database.dbQueue.write { db in
                try workspace.insert(db)
                try project.insert(db)
                try meeting.insert(db)
                try segment.insert(db)
            }
            await searchIndexer.drain()

            try await database.dbQueue.write { db in
                _ = try WorkspaceRecord.deleteOne(db, key: workspace.id)
            }
            await searchIndexer.drain()

            let counts = try await database.dbQueue.read { db in
                try (
                    Int.fetchOne(db, sql: "SELECT COUNT(*) FROM search_documents") ?? -1,
                    Int.fetchOne(db, sql: "SELECT COUNT(*) FROM search_documents_fts") ?? -1
                )
            }
            #expect(counts.0 == 0)
            #expect(counts.1 == 0)
        }

        @Test
        func missingFTSRowTriggersARepairingRebuild() async throws {
            let database = try AppDatabaseManager(path: ":memory:")
            let searchIndexer = BackgroundJobWorker(
                dbQueue: database.dataStore,
                screenshotAnalyzer: ScreenshotAnalysisService(runtime: TestPiRuntime { _ in TestPiTransport() }.service)
            )
            let workspace = Self.makeWorkspace()
            let meeting = Self.makeMeeting(workspaceID: workspace.id)
            try await database.dbQueue.write { db in
                try workspace.insert(db)
                try meeting.insert(db)
            }
            await searchIndexer.drain()

            try await database.dbQueue.write { db in
                let fetchedRowID = try Int64.fetchOne(
                    db,
                    sql: "SELECT id FROM search_documents WHERE kind = 'meeting' AND sourceId = ?",
                    arguments: [meeting.id]
                )
                let rowID = try #require(fetchedRowID)
                try db.execute(sql: "DELETE FROM search_documents_fts WHERE rowid = ?", arguments: [rowID])
            }
            await searchIndexer.drain()

            let result = try await SearchQueryService.searchMeetingSidebarPage(
                workspaceId: workspace.id,
                query: "検索会議",
                limit: 20,
                dbQueue: database.dbQueue
            )
            #expect(result.items.map(\.id) == [meeting.id])
        }

        @Test
        func sourceMutationInvalidatesRelevanceCursorBeforeIndexingCompletes() async throws {
            let database = try AppDatabaseManager(path: ":memory:")
            let searchIndexer = BackgroundJobWorker(
                dbQueue: database.dataStore,
                screenshotAnalyzer: ScreenshotAnalysisService(runtime: TestPiRuntime { _ in TestPiTransport() }.service)
            )
            let workspace = Self.makeWorkspace()
            let first = Self.makeMeeting(workspaceID: workspace.id)
            let second = Self.makeMeeting(workspaceID: workspace.id)
            try await database.dbQueue.write { db in
                try workspace.insert(db)
                try first.insert(db)
                try second.insert(db)
            }
            await searchIndexer.drain()

            let firstPage = try await SearchQueryService.searchMeetingSidebarPage(
                workspaceId: workspace.id,
                query: "検索会議",
                limit: 1,
                dbQueue: database.dbQueue
            )
            let cursor = try #require(firstPage.nextCursor)
            let removedID = try #require(firstPage.items.first?.id)
            try await database.dbQueue.write { db in
                _ = try MeetingRecord.deleteOne(db, key: removedID)
            }

            let refreshedPage = try await SearchQueryService.searchMeetingSidebarPage(
                workspaceId: workspace.id,
                query: "検索会議",
                after: cursor,
                limit: 1,
                dbQueue: database.dbQueue
            )
            #expect(refreshedPage.replacesResults)
            #expect(refreshedPage.items.count == 1)
            #expect(refreshedPage.items.first?.id != removedID)
        }

        @Test
        func explicitRebuildRetokenizesRowsWithUnchangedSourceHashes() async throws {
            let database = try AppDatabaseManager(path: ":memory:")
            let searchIndexer = BackgroundJobWorker(
                dbQueue: database.dataStore,
                screenshotAnalyzer: ScreenshotAnalysisService(runtime: TestPiRuntime { _ in TestPiTransport() }.service)
            )
            let workspace = Self.makeWorkspace()
            let meeting = Self.makeMeeting(workspaceID: workspace.id)
            try await database.dbQueue.write { db in
                try workspace.insert(db)
                try meeting.insert(db)
            }
            await searchIndexer.drain()

            try await database.dbQueue.write { db in
                let fetchedRowID = try Int64.fetchOne(
                    db,
                    sql: "SELECT id FROM search_documents WHERE kind = 'meeting' AND sourceId = ?",
                    arguments: [meeting.id]
                )
                let rowID = try #require(fetchedRowID)
                try db.execute(
                    sql: """
                    UPDATE search_documents_fts
                    SET title = '破損内容', description = '', summary = '', calendar = '', tags = '',
                        projectPath = '', ocr = '', caption = ''
                    WHERE rowid = ?
                    """,
                    arguments: [rowID]
                )
            }

            try await searchIndexer.requestRebuild()
            let result = try await SearchQueryService.searchMeetingSidebarPage(
                workspaceId: workspace.id,
                query: "検索会議",
                limit: 20,
                dbQueue: database.dbQueue
            )
            #expect(result.items.map(\.id) == [meeting.id])
        }

        @Test
        func failedIndexWaitsForAnExplicitRebuildRequest() async throws {
            let database = try AppDatabaseManager(path: ":memory:")
            let searchIndexer = BackgroundJobWorker(
                dbQueue: database.dataStore,
                screenshotAnalyzer: ScreenshotAnalysisService(runtime: TestPiRuntime { _ in TestPiTransport() }.service)
            )
            let workspace = Self.makeWorkspace()
            let meeting = Self.makeMeeting(workspaceID: workspace.id)
            try await database.dbQueue.write { db in
                try workspace.insert(db)
                try meeting.insert(db)
                try db.execute(
                    sql: "UPDATE search_index_state SET phase = 'failed' WHERE indexKind = 'fts'"
                )
            }

            await searchIndexer.drain()
            let paused = try await database.dbQueue.read { db in
                try (
                    Int.fetchOne(db, sql: "SELECT COUNT(*) FROM search_documents") ?? -1,
                    Int.fetchOne(
                        db,
                        sql: "SELECT COUNT(*) FROM jobs_background WHERE indexKind = 'fts'"
                    ) ?? -1
                )
            }
            #expect(paused.0 == 0)
            #expect(paused.1 > 0)

            try await searchIndexer.requestRebuild()
            let resumed = try await database.dbQueue.read { db in
                try (
                    String.fetchOne(db, sql: "SELECT phase FROM search_index_state WHERE indexKind = 'fts'"),
                    Int.fetchOne(
                        db,
                        sql: "SELECT COUNT(*) FROM jobs_background WHERE indexKind = 'fts'"
                    ) ?? -1
                )
            }
            #expect(resumed.0 == "ready")
            #expect(resumed.1 == 0)
        }

        @Test(arguments: [5, 6])
        func transientDatabaseFailurePreservesTheJobRetryBudget(code: Int32) async throws {
            let database = try AppDatabaseManager(path: ":memory:")
            let searchIndexer = BackgroundJobWorker(
                dbQueue: database.dataStore,
                screenshotAnalyzer: ScreenshotAnalysisService(runtime: TestPiRuntime { _ in TestPiTransport() }.service)
            )
            let workspace = Self.makeWorkspace()
            let meeting = Self.makeMeeting(workspaceID: workspace.id)
            try await database.dbQueue.write { db in
                try workspace.insert(db)
                try meeting.insert(db)
            }
            await searchIndexer.drain()
            let changedMeeting = {
                var changed = meeting
                changed.name = "復旧後の検索会議"
                return changed
            }()
            try await database.dbQueue.write { db in
                try changedMeeting.update(db)
                try db.execute(sql: "UPDATE jobs_background SET attempts = 4 WHERE targetKind = 'meeting'")
                db.add(function: DatabaseFunction("failSearchWrite", argumentCount: 0) { _ in
                    throw DatabaseError(resultCode: ResultCode(rawValue: code))
                })
                try db.execute(sql: """
                CREATE TEMP TRIGGER fail_search_write BEFORE UPDATE ON search_documents BEGIN
                    SELECT failSearchWrite();
                END;
                """)
            }

            await searchIndexer.drain()
            try await database.dbQueue.write { db in
                let job = try #require(try Row.fetchOne(db, sql: "SELECT * FROM jobs_background WHERE targetKind = 'meeting'"))
                #expect(job["attempts"] as Int == 4)
                #expect(job["status"] as String == "pending")
                #expect(job["lastErrorCode"] as String == "sqlite:\(code):\(code)")
                #expect(job["availableAt"] as Date > Date.now)
                #expect(try String.fetchOne(db, sql: "SELECT phase FROM search_index_state WHERE indexKind = 'fts'") == "ready")
                try db.execute(sql: "DROP TRIGGER fail_search_write")
                try db.execute(sql: "UPDATE jobs_background SET availableAt = ?", arguments: [Date.distantPast])
            }
            await searchIndexer.drain()
            let results = try await SearchQueryService.searchMeetingSidebarPage(
                workspaceId: workspace.id, query: "復旧後", limit: 20, dbQueue: database.dbQueue
            )
            #expect(results.items.map(\.id) == [meeting.id])
        }

        @Test(arguments: [5, 6])
        func transientReleaseFailureIsRetriedWithoutWaitingForTheLease(code: Int32) async throws {
            let database = try AppDatabaseManager(path: ":memory:")
            let searchIndexer = BackgroundJobWorker(
                dbQueue: database.dataStore,
                screenshotAnalyzer: ScreenshotAnalysisService(runtime: TestPiRuntime { _ in TestPiTransport() }.service)
            )
            let workspace = Self.makeWorkspace()
            let meeting = Self.makeMeeting(workspaceID: workspace.id)
            try await database.dbQueue.write { db in
                try workspace.insert(db)
                try meeting.insert(db)
            }
            await searchIndexer.drain()
            try await database.dbQueue.write { db in
                var changed = meeting
                changed.name = "解放後の検索会議"
                try changed.update(db)
                try db.execute(sql: "UPDATE jobs_background SET attempts = 4 WHERE targetKind = 'meeting'")
                db.add(function: DatabaseFunction("failLockedWrite", argumentCount: 0) { _ in
                    throw DatabaseError(resultCode: ResultCode(rawValue: code))
                })
                try db.execute(sql: """
                CREATE TEMP TRIGGER fail_index_write BEFORE UPDATE ON search_documents BEGIN
                    SELECT failLockedWrite();
                END;
                CREATE TEMP TRIGGER fail_job_release BEFORE UPDATE ON jobs_background
                WHEN OLD.status = 'processing' AND NEW.status = 'pending' BEGIN
                    SELECT failLockedWrite();
                END;
                """)
            }
            await searchIndexer.drain()
            try await database.dbQueue.write { db in
                let job = try #require(try Row.fetchOne(db, sql: "SELECT * FROM jobs_background WHERE targetKind = 'meeting'"))
                #expect(job["status"] as String == "processing")
                #expect(job["attempts"] as Int == 5)
                #expect(job["leaseExpiresAt"] as Date > Date.now)
                try db.execute(sql: "DROP TRIGGER fail_index_write; DROP TRIGGER fail_job_release")
            }
            await searchIndexer.drain()
            try await database.dbQueue.write { db in
                let job = try #require(try Row.fetchOne(db, sql: "SELECT * FROM jobs_background WHERE targetKind = 'meeting'"))
                #expect(job["status"] as String == "pending")
                #expect(job["attempts"] as Int == 4)
                try db.execute(sql: "UPDATE jobs_background SET availableAt = ?", arguments: [Date.distantPast])
            }
            await searchIndexer.drain()
            let results = try await SearchQueryService.searchMeetingSidebarPage(
                workspaceId: workspace.id, query: "解放後", limit: 20, dbQueue: database.dbQueue
            )
            #expect(results.items.map(\.id) == [meeting.id])
        }

        @Test
        func transientLockDoesNotPermanentlyFailTheIndex() async throws {
            let url = FileManager.default.temporaryDirectory.appending(path: "search-lock-\(UUID.v7()).sqlite")
            defer { try? FileManager.default.removeItem(at: url) }
            let database = try AppDatabaseManager(path: url.path)
            let searchIndexer = BackgroundJobWorker(
                dbQueue: database.dataStore,
                screenshotAnalyzer: ScreenshotAnalysisService(runtime: TestPiRuntime { _ in TestPiTransport() }.service)
            )
            await searchIndexer.drain()
            try database.close()
            var blockerConfiguration = AppDatabaseManager.configuration()
            blockerConfiguration.allowsUnsafeTransactions = true
            let blocker = try DatabaseQueue(path: url.path, configuration: blockerConfiguration)
            defer { try? blocker.close() }
            var configuration = AppDatabaseManager.configuration()
            configuration.busyMode = .callback { _ in
                try? blocker.writeWithoutTransaction { try $0.execute(sql: "COMMIT") }
                return false
            }
            let queue = try DatabaseQueue(path: url.path, configuration: configuration)
            defer { try? queue.close() }
            let worker = BackgroundJobWorker(
                dbQueue: queue,
                screenshotAnalyzer: ScreenshotAnalysisService(runtime: TestPiRuntime { _ in TestPiTransport() }.service)
            )
            try await blocker.writeWithoutTransaction { try $0.execute(sql: "BEGIN EXCLUSIVE") }
            await worker.drain()
            try await queue.read { db throws in
                #expect(try String.fetchOne(db, sql: "SELECT phase FROM search_index_state WHERE indexKind = 'fts'") == "ready")
                #expect(try String.fetchOne(db, sql: "SELECT lastErrorCode FROM search_index_state WHERE indexKind = 'fts'") == "sqlite:5:5")
            }
            // An explicit drain can run immediately after the lock has been released.
            await worker.drain()
            try await queue.read { db throws in
                #expect(try String.fetchOne(db, sql: "SELECT phase FROM search_index_state WHERE indexKind = 'fts'") == "ready")
                #expect(try String.fetchOne(db, sql: "SELECT lastErrorCode FROM search_index_state WHERE indexKind = 'fts'") == nil)
            }
            await worker.stop()
        }

        @Test
        func permanentlyInvalidJobStopsAfterFiveAttempts() async throws {
            let database = try AppDatabaseManager(path: ":memory:")
            let searchIndexer = BackgroundJobWorker(
                dbQueue: database.dataStore,
                screenshotAnalyzer: ScreenshotAnalysisService(runtime: TestPiRuntime { _ in TestPiTransport() }.service)
            )
            let targetID = UUID.v7()
            try await database.dbQueue.write { db in
                try db.execute(sql: "UPDATE search_index_state SET phase = 'ready' WHERE indexKind = 'fts'")
                try db.execute(
                    sql: """
                    INSERT INTO jobs_background(
                        indexKind, targetKind, targetKey, availableAt, updatedAt
                    ) VALUES('fts', 'invalid', ?, ?, ?)
                    """,
                    arguments: [targetID, Date(), Date()]
                )
            }

            for _ in 0 ..< 4 {
                await searchIndexer.drain()
                try await database.dbQueue.write { db in
                    try db.execute(
                        sql: "UPDATE jobs_background SET availableAt = ? WHERE targetKey = ?",
                        arguments: [Date.distantPast, targetID]
                    )
                }
            }
            let attempts = try await database.dbQueue.read { db in
                try Int.fetchOne(db, sql: "SELECT attempts FROM jobs_background WHERE targetKey = ?", arguments: [targetID])
            }
            #expect(attempts == 4)
            await searchIndexer.drain()

            let result = try await database.dbQueue.read { db in
                try (
                    Int.fetchOne(db, sql: "SELECT COUNT(*) FROM jobs_background WHERE targetKey = ?", arguments: [targetID]),
                    String.fetchOne(db, sql: "SELECT phase FROM search_index_state WHERE indexKind = 'fts'")
                )
            }
            #expect(result.0 == 0)
            #expect(result.1 == "failed")
        }

        @Test
        func calendarUpdateQueuesOnlyReferencingMeetings() async throws {
            let database = try AppDatabaseManager(path: ":memory:")
            let searchIndexer = BackgroundJobWorker(
                dbQueue: database.dataStore,
                screenshotAnalyzer: ScreenshotAnalysisService(runtime: TestPiRuntime { _ in TestPiTransport() }.service)
            )
            let workspace = Self.makeWorkspace()
            let event = Self.makeCalendarEvent()
            let linkedMeeting = {
                var meeting = Self.makeMeeting(workspaceID: workspace.id)
                meeting.calendarEventIcalUid = event.icalUid
                meeting.calendarEventRecurrenceId = event.recurrenceId
                return meeting
            }()
            let unrelatedMeeting = Self.makeMeeting(workspaceID: workspace.id)
            try await database.dbQueue.write { db in
                try workspace.insert(db)
                try CalendarEventRecord.upsert(event: event, now: .now, in: db)
                try linkedMeeting.insert(db)
                try unrelatedMeeting.insert(db)
            }
            await searchIndexer.drain()

            try await database.dbQueue.write { db in
                try db.execute(
                    sql: "UPDATE calendar_events SET title = ? WHERE ical_uid = ? AND recurrence_id = ?",
                    arguments: ["更新された予定", event.icalUid, event.recurrenceId]
                )
            }

            let queuedMeetingIDs = try await database.dbQueue.read { db in
                try UUID.fetchAll(
                    db,
                    sql: "SELECT targetKey FROM jobs_background WHERE indexKind = 'fts' AND targetKind = 'meeting'"
                )
            }
            #expect(queuedMeetingIDs == [linkedMeeting.id])
        }

        @Test
        func projectUpdatesQueueOnlyTheChangedContentOrHierarchy() async throws {
            let database = try AppDatabaseManager(path: ":memory:")
            let searchIndexer = BackgroundJobWorker(
                dbQueue: database.dataStore,
                screenshotAnalyzer: ScreenshotAnalysisService(runtime: TestPiRuntime { _ in TestPiTransport() }.service)
            )
            let workspace = Self.makeWorkspace()
            let firstRoot = ProjectRecord(
                id: .v7(),
                workspaceId: workspace.id,
                parentProjectId: nil,
                name: "First",
                createdAt: .now,
                projectType: .internal
            )
            let child = ProjectRecord(
                id: .v7(),
                workspaceId: workspace.id,
                parentProjectId: firstRoot.id,
                name: "Child",
                createdAt: .now,
                projectType: nil
            )
            let unrelated = ProjectRecord(
                id: .v7(),
                workspaceId: workspace.id,
                parentProjectId: nil,
                name: "Unrelated",
                createdAt: .now,
                projectType: .internal
            )
            try await database.dbQueue.write { db in
                try workspace.insert(db)
                try firstRoot.insert(db)
                try child.insert(db)
                try unrelated.insert(db)
            }
            await searchIndexer.drain()

            try await database.dbQueue.write { db in
                try db.execute(
                    sql: "UPDATE projects SET description = ? WHERE id = ?",
                    arguments: ["Changed", child.id]
                )
            }
            let contentJobs = try await database.dbQueue.read { db in
                try Row.fetchAll(
                    db,
                    sql: "SELECT targetKind, targetKey FROM jobs_background WHERE indexKind = 'fts'"
                ).map { ($0["targetKind"] as String, $0["targetKey"] as UUID) }
            }
            #expect(contentJobs.count == 1)
            #expect(contentJobs.first?.0 == "project")
            #expect(contentJobs.first?.1 == child.id)
            await searchIndexer.drain()

            let unrelatedUpdatedAt = try await database.dbQueue.read { db in
                try Date.fetchOne(
                    db,
                    sql: "SELECT updatedAt FROM search_documents WHERE kind = 'project' AND sourceId = ?",
                    arguments: [unrelated.id]
                )
            }
            try await database.dbQueue.write { db in
                try db.execute(
                    sql: "UPDATE projects SET name = ? WHERE id = ?",
                    arguments: ["Renamed", firstRoot.id]
                )
            }
            let hierarchyJobs = try await database.dbQueue.read { db in
                try Row.fetchAll(
                    db,
                    sql: "SELECT targetKind, targetKey FROM jobs_background WHERE indexKind = 'fts'"
                ).map { ($0["targetKind"] as String, $0["targetKey"] as UUID) }
            }
            #expect(hierarchyJobs.count == 1)
            #expect(hierarchyJobs.first?.0 == "projectHierarchy")
            #expect(hierarchyJobs.first?.1 == firstRoot.id)
            await searchIndexer.drain()

            let unrelatedUpdatedAfterHierarchyChange = try await database.dbQueue.read { db in
                try Date.fetchOne(
                    db,
                    sql: "SELECT updatedAt FROM search_documents WHERE kind = 'project' AND sourceId = ?",
                    arguments: [unrelated.id]
                )
            }
            let projectIDs = try await SearchQueryService.searchProjectIDs(
                workspaceID: workspace.id,
                query: "Renamed Child",
                limit: 20,
                dbQueue: database.dbQueue
            )
            #expect(unrelatedUpdatedAfterHierarchyChange == unrelatedUpdatedAt)
            #expect(projectIDs == [child.id])
        }

        @Test
        func migrationFromV34PreservesExistingSearchSources() throws {
            let queue = try DatabaseQueue()
            try AppDatabaseManager.migrator.migrate(queue, upTo: "v34_meetingRecordingStartedAt")
            let workspace = Self.makeWorkspace()
            let project = ProjectRecord(
                id: .v7(),
                workspaceId: workspace.id,
                path: "既存プロジェクト",
                createdAt: .now,
                description: "移行前の説明"
            )
            var meeting = Self.makeMeeting(workspaceID: workspace.id)
            meeting.projectId = project.id
            let segment = Self.makeSegment(meetingID: meeting.id, text: "移行前の文字起こし", offset: 10)
            try queue.write { db in
                try insertLegacyWorkspace(workspace, in: db)
                try db.execute(
                    sql: """
                    INSERT INTO projects (
                        id, vaultId, parentProjectId, name, nameKey, createdAt,
                        description, projectType, revision
                    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?);
                    INSERT INTO meetings (id, vaultId, projectId, name, status, duration, createdAt, updatedAt)
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?)
                    """,
                    arguments: [
                        project.id, project.workspaceId, project.parentProjectId, project.name,
                        project.nameKey, project.createdAt, project.description,
                        project.projectType, project.revision,
                        meeting.id, meeting.workspaceId, meeting.projectId, meeting.name,
                        meeting.status, meeting.duration, meeting.createdAt, meeting.updatedAt,
                    ]
                )
                try db.execute(
                    sql: """
                    INSERT INTO transcript_segments (
                        id, meetingId, sessionId, startTime, endTime, text,
                        translatedText, isConfirmed, speakerLabel
                    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
                    """,
                    arguments: [
                        segment.id, segment.meetingId, segment.sessionId, segment.startTime,
                        segment.endTime, segment.text, segment.translatedText,
                        segment.isConfirmed, segment.audioSource,
                    ]
                )
            }

            try AppDatabaseManager.migrator.migrate(queue)

            let snapshot = try queue.read { db in
                try (
                    ProjectRecord.fetchOne(db, key: project.id),
                    MeetingRecord.fetchOne(db, key: meeting.id),
                    fetchTranscriptContent(id: segment.id, in: db),
                    String.fetchOne(db, sql: "SELECT phase FROM search_index_state WHERE indexKind = 'fts'"),
                    Int.fetchOne(db, sql: "SELECT COUNT(*) FROM search_documents") ?? -1
                )
            }
            #expect(snapshot.0?.description == "移行前の説明")
            #expect(snapshot.1?.projectId == project.id)
            #expect(snapshot.2?.text == "移行前の文字起こし")
            #expect(snapshot.3 == "pending")
            #expect(snapshot.4 == 0)
        }

        @Test
        func migrationFromV35PreservesSourcesAndRebuildsSummaryIndex() async throws {
            let queue = try DatabaseQueue()
            try AppDatabaseManager.migrator.migrate(queue, upTo: "v35_searchDocuments")
            let workspace = Self.makeWorkspace()
            let meeting = Self.makeMeeting(workspaceID: workspace.id)
            try await queue.write { db in
                try insertLegacyWorkspace(workspace, in: db)
                try db.execute(
                    sql: """
                    INSERT INTO meetings (id, vaultId, projectId, name, status, duration, createdAt, updatedAt)
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?);
                    INSERT INTO summaries (meetingId, title, document, createdAt)
                    VALUES (?, 'Preserved', ?, ?)
                    """,
                    arguments: [
                        meeting.id, meeting.workspaceId, meeting.projectId, meeting.name,
                        meeting.status, meeting.duration, meeting.createdAt, meeting.updatedAt,
                        meeting.id, Self.summaryDocument(body: "移行後検索対象").databaseJSONString(), Date.now,
                    ]
                )
                try db.execute(
                    sql: """
                    INSERT INTO search_documents(
                        kind, sourceId, vaultId, meetingId, projectId,
                        sourceContentHash, indexGeneration, updatedAt
                    ) VALUES('meeting', ?, ?, ?, NULL, 'v35-hash', 1, ?)
                    """,
                    arguments: [meeting.id, workspace.id, meeting.id, Date.now]
                )
                try db.execute(
                    sql: """
                    INSERT INTO search_documents_fts(rowid, title, description, calendar, tags, projectPath)
                    VALUES(?, ?, '', '', '', '')
                    """,
                    arguments: [db.lastInsertedRowID, meeting.name]
                )
                try db.execute(sql: "UPDATE search_index_state SET phase = 'ready' WHERE indexKind = 'fts'")
            }

            try AppDatabaseManager.migrator.migrate(queue)

            let migrated = try await queue.read { db in
                try (
                    MeetingRecord.fetchOne(db, key: meeting.id),
                    SummaryContent.fetchOne(db, key: meeting.id),
                    Set(String.fetchAll(db, sql: "SELECT name FROM pragma_table_info('search_documents_fts')")),
                    String.fetchOne(db, sql: "SELECT phase FROM search_index_state WHERE indexKind = 'fts'"),
                    Int.fetchOne(db, sql: "SELECT COUNT(*) FROM search_documents_fts") ?? -1
                )
            }
            #expect(migrated.0?.id == meeting.id)
            #expect(migrated.1?.title == "Preserved")
            #expect(migrated.2.contains("summary"))
            #expect(migrated.3 == "pending")
            #expect(migrated.4 == 0)

            let indexer = BackgroundJobWorker(
                dbQueue: queue,
                screenshotAnalyzer: ScreenshotAnalysisService(runtime: TestPiRuntime { _ in TestPiTransport() }.service)
            )
            await indexer.drain()
            let result = try await SearchQueryService.searchMeetingSidebarPage(
                workspaceId: workspace.id,
                query: "移行後検索対象",
                limit: 20,
                dbQueue: queue
            )
            #expect(result.items.map(\.id) == [meeting.id])
        }

        @Test
        func summarySearchMigrationCanBeRerun() throws {
            let database = try AppDatabaseManager(path: ":memory:")

            try database.dbQueue.write { db in
                try SummarySearchMigration.migrate(in: db)
            }

            let triggerCount = try database.dbQueue.read { db in
                try Int.fetchOne(
                    db,
                    sql: "SELECT COUNT(*) FROM sqlite_master WHERE type = 'trigger' AND name LIKE 'search_queue_summaries_%' AND tbl_name = 'summaries'"
                ) ?? 0
            }
            #expect(triggerCount == 3)
        }

        @Test
        func schemaSignatureIncludesFTSShadowTables() throws {
            let database = try AppDatabaseManager(path: ":memory:")
            let matches = try database.dbQueue.read { db in
                try AppDatabaseManager.hasExpectedCurrentSchema(db)
            }
            let shadows = try database.dbQueue.read { db in
                try String.fetchAll(
                    db,
                    sql: "SELECT name FROM sqlite_master WHERE name LIKE 'search_documents_fts_%' ORDER BY name"
                )
            }
            #expect(matches)
            #expect(shadows.contains("search_documents_fts_config"))
            #expect(shadows.contains("search_documents_fts_data"))
        }

        private nonisolated static func makeWorkspace() -> WorkspaceRecord {
            WorkspaceRecord(
                id: .v7(),
                path: "/tmp/search-index-workspace",
                name: "Search",
                createdAt: .now,
                lastOpenedAt: .now
            )
        }

        private nonisolated static func summaryDocument(body: String) -> SummaryDocument {
            SummaryDocument(
                title: "Excluded title",
                description: "Excluded description",
                sections: [SummarySection(id: .v7(), heading: "", blocks: [.paragraph(body)])],
                tags: ["Excluded tag"],
                actionItems: [.init(title: "Excluded action", assignee: "Excluded assignee")]
            )
        }

        private nonisolated static func makeMeeting(workspaceID: UUID) -> MeetingRecord {
            MeetingRecord(
                id: .v7(),
                workspaceId: workspaceID,
                projectId: nil,
                name: "検索会議",
                createdAt: .now,
                updatedAt: .now
            )
        }

        private nonisolated static func makeSegment(
            meetingID: UUID,
            text: String,
            translatedText: String? = nil,
            offset: TimeInterval,
            isConfirmed: Bool = true
        ) -> TranscriptContent {
            let start = Date(timeIntervalSince1970: 1_800_000_000 + offset)
            return TranscriptContent(
                id: .v7(),
                meetingId: meetingID,
                startTime: start,
                endTime: start.addingTimeInterval(5),
                text: text,
                translatedText: translatedText,
                isConfirmed: isConfirmed
            )
        }

        private nonisolated static func makeCalendarEvent() -> CalendarEvent {
            let start = Date(timeIntervalSince1970: 1_800_000_000)
            return CalendarEvent(
                id: "search-index-event",
                calendarID: "primary",
                calendarName: "Primary",
                calendarColorHex: nil,
                platformId: "search-index-event",
                title: "検索予定",
                description: "",
                icalUid: "search-index@example.com",
                startDate: start,
                endDate: start.addingTimeInterval(3600),
                isAllDay: false,
                conferenceURI: nil
            )
        }
    }

#endif
