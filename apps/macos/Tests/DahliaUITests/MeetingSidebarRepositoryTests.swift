import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB
import SQLite3
import Synchronization
@testable import DahliaAI
@testable import DahliaDomain
@testable import DahliaUI

#if canImport(Testing)
    import Testing

    struct MeetingSidebarRepositoryTests {
        @Test
        func paginatesNewestMeetingsInBoundedBatches() throws {
            let fixture = try MeetingSidebarRepositoryFixture()
            let start = Date(timeIntervalSince1970: 1_800_000_000)
            var insertedIDs: [UUID] = []

            try fixture.manager.dbQueue.write { db in
                for index in 0 ..< 52 {
                    try insertedIDs.append(fixture.insertMeeting(
                        name: "Meeting \(index)",
                        createdAt: start.addingTimeInterval(TimeInterval(index)),
                        in: db
                    ))
                }
            }

            let firstPage = try fixture.manager.dbQueue.read { db in
                try SearchQueryService.fetchMeetingSidebarPage(
                    workspaceId: fixture.workspace.id,
                    limit: 50,
                    in: db
                )
            }
            let secondPage = try fixture.manager.dbQueue.read { db in
                try SearchQueryService.fetchMeetingSidebarPage(
                    workspaceId: fixture.workspace.id,
                    after: firstPage.nextCursor,
                    limit: 50,
                    in: db
                )
            }

            #expect(firstPage.items.count == 50)
            #expect(firstPage.items.map(\.id) == Array(insertedIDs.reversed().prefix(50)))
            #expect(firstPage.hasMore)
            #expect(firstPage.groups.flatMap(\.meetings).map(\.id) == firstPage.items.map(\.id))
            #expect(secondPage.items.map(\.id) == Array(insertedIDs.prefix(2).reversed()))
            #expect(!secondPage.hasMore)
        }

        @Test
        func ordersAndGroupsMeetingsByRecordingStartWithCreationFallback() throws {
            let fixture = try MeetingSidebarRepositoryFixture()
            let start = Date(timeIntervalSince1970: 1_800_000_000)
            let unrecordedID = try fixture.manager.dbQueue.write { db in
                try fixture.insertMeeting(
                    name: "Unrecorded",
                    createdAt: start.addingTimeInterval(100),
                    in: db
                )
            }
            let recordedID = try fixture.manager.dbQueue.write { db in
                try fixture.insertMeeting(
                    name: "Recorded",
                    createdAt: start,
                    recordingStartedAt: start.addingTimeInterval(200),
                    in: db
                )
            }

            let page = try fixture.manager.dbQueue.read { db in
                try SearchQueryService.fetchMeetingSidebarPage(
                    workspaceId: fixture.workspace.id,
                    limit: 50,
                    in: db
                )
            }

            #expect(page.items.map(\.id) == [recordedID, unrecordedID])
            #expect(page.items.map(\.effectiveRecordingStartedAt) == [
                start.addingTimeInterval(200),
                start.addingTimeInterval(100),
            ])
            #expect(page.groups.flatMap(\.meetings).map(\.id) == [recordedID, unrecordedID])
        }

        @Test
        func sidebarQueryUsesRecordingStartIndex() throws {
            let fixture = try MeetingSidebarRepositoryFixture()

            let plan = try fixture.manager.dbQueue.read { db in
                try Row.fetchAll(
                    db,
                    sql: """
                    EXPLAIN QUERY PLAN
                    SELECT meetings.id
                    FROM meetings
                    WHERE meetings.workspace_id = ?
                    ORDER BY COALESCE(meetings.recordingStartedAt, meetings.createdAt) DESC,
                             meetings.id DESC
                    LIMIT 50
                    """,
                    arguments: [fixture.workspace.id]
                ).map { $0["detail"] as String }
            }

            #expect(plan.contains { $0.contains("meetings_on_workspace_id_recordingStartedAt_createdAt_id") })
        }

        @Test
        func upgradedDatabaseSeeksMeetingDisplayQueriesByIndex() throws {
            let queue = try DatabaseQueue(configuration: AppDatabaseManager.configuration())
            try AppDatabaseManager.migrator.migrate(queue, upTo: "v59_chatHistory")
            let workspace = WorkspaceRecord(id: .v7(), path: nil, name: "Preserved", createdAt: .now, lastOpenedAt: .now)
            let meetingID = UUID.v7()
            try queue.write { db in
                try workspace.insert(db)
                try db.execute(
                    sql: "INSERT INTO meetings(id, workspace_id, name, createdAt, updatedAt) VALUES (?, ?, 'Kept', ?, ?)",
                    arguments: [meetingID, workspace.id, Date.now, Date.now]
                )
            }
            try AppDatabaseManager.migrator.migrate(queue)

            let queries = Mutex<[String]>([])
            try queue.writeWithoutTransaction { db in
                db.trace { event in queries.withLock { $0.append(event.expandedDescription) } }
            }
            let page = try queue.read { db in
                _ = try TextContentAccess.availability(entity: .transcript, id: meetingID, in: db)
                return try SearchQueryService.fetchMeetingProjectPage(
                    key: .project(.v7()), workspaceId: workspace.id, after: nil, limit: 50, in: db
                )
            }
            let unassigned = try queue.read { db in
                try SearchQueryService.fetchMeetingProjectPage(key: .unassigned, workspaceId: workspace.id, after: nil, limit: 50, in: db)
            }
            _ = try MeetingReadStore(database: queue).fetchSummaryScreenshots(forMeetingId: meetingID)
            try queue.writeWithoutTransaction { $0.trace(nil) }
            #expect(page.items.isEmpty)
            #expect(unassigned.items.map(\.meetingId) == [meetingID])

            let captured = queries.withLock { $0 }
            try queue.read { db in
                for (marker, index) in [
                    ("meetings.projectId = ", "meetings_on_workspace_id_projectId_recordingStartedAt_createdAt_id"),
                    ("meetings.projectId IS NULL", "meetings_on_workspace_id_projectId_recordingStartedAt_createdAt_id"),
                    ("informativeReason", "sqlite_autoindex_files_1"),
                ] {
                    let sql = try #require(captured.first { $0.contains(marker) && !$0.hasPrefix("EXPLAIN") })
                    let plan = try Row.fetchAll(db, sql: "EXPLAIN QUERY PLAN " + sql).map { $0["detail"] as String }
                    #expect(plan.contains { $0.contains(index) }, Comment(rawValue: plan.joined(separator: " | ")))
                    #expect(!plan.contains { $0.hasPrefix("SCAN") }, Comment(rawValue: plan.joined(separator: " | ")))
                }
            }
        }

        @Test
        func searchesIndexedMetadataButNotTranscriptText() async throws {
            let fixture = try MeetingSidebarRepositoryFixture()
            let expected = try fixture.insertSearchFixtures()
            await fixture.searchIndexer.drain()

            #expect(try await fixture.resultIDs(query: "Quarterly") == [expected.title])
            #expect(try await fixture.resultIDs(query: "budget") == [expected.description])
            #expect(try await fixture.resultIDs(query: "Acme/Zephyr").isEmpty)
            #expect(try await fixture.resultIDs(query: "Launch") == [expected.calendar])
            #expect(try await fixture.resultIDs(query: "Customer") == [expected.tag])
            #expect(try await fixture.resultIDs(query: "verbatimneedle").isEmpty)
            #expect(try await fixture.resultIDs(query: "%_") == [expected.literal])
            #expect(try await fixture.resultIDs(query: "resume") == [expected.localized])
            #expect(try await fixture.resultIDs(query: "Priority") == [expected.separatorTag])
        }

        @Test
        func filtersByProjectHierarchyTagsAndDateBounds() async throws {
            let fixture = try MeetingSidebarRepositoryFixture()
            let startDate = Date(timeIntervalSince1970: 1_800_000_000)
            let endDate = startDate.addingTimeInterval(86400)
            let values = try fixture.insertAdvancedSearchFixtures(
                startDate: startDate,
                endDate: endDate
            )
            await fixture.searchIndexer.drain()

            let page = try await SearchQueryService.searchMeetingSidebarPage(
                workspaceId: fixture.workspace.id,
                criteria: MeetingSearchCriteria(
                    text: "Needle",
                    projectIDs: [values.projectID],
                    tagIDs: [values.tagID],
                    startDate: startDate,
                    endDate: endDate
                ),
                limit: 50,
                dbQueue: fixture.manager.dbQueue
            )

            #expect(page.items.map(\.id) == [values.meetingID])
            #expect(page.items.first?.searchMatchContext?.kind == .title)
        }

        @Test
        func reportsTheMetadataThatMatchedFreeText() async throws {
            let fixture = try MeetingSidebarRepositoryFixture()
            _ = try fixture.insertSearchFixtures()
            await fixture.searchIndexer.drain()

            let page = try await SearchQueryService.searchMeetingSidebarPage(
                workspaceId: fixture.workspace.id,
                criteria: MeetingSearchCriteria(text: "budget"),
                limit: 50,
                dbQueue: fixture.manager.dbQueue
            )

            #expect(page.items.count == 1)
            #expect(page.items.first?.searchMatchContext?.kind == .description)
            #expect(page.items.first?.searchMatchContext?.text.contains("budget") == true)
            #expect(page.items.first?.searchMatchContext?.text.hasPrefix("…") == true)

            let tagPage = try await SearchQueryService.searchMeetingSidebarPage(
                workspaceId: fixture.workspace.id,
                criteria: MeetingSearchCriteria(text: "Customer"),
                limit: 50,
                dbQueue: fixture.manager.dbQueue
            )
            #expect(tagPage.items.first?.searchMatchContext?.text == "Important Customer")
            #expect(tagPage.items.first?.searchMatchContext?.colorHex == "#808080")
        }

        @Test
        func fetchesSelectedMeetingDetailSeparately() throws {
            let fixture = try MeetingSidebarRepositoryFixture()
            let meetingID = try fixture.insertSelectedDetailFixture()

            let overview = try fixture.manager.dbQueue.read { db in
                try SearchQueryService.fetchMeetingDetail(
                    id: meetingID,
                    workspaceId: fixture.workspace.id,
                    in: db
                )
            }
            let item = try #require(overview)

            #expect(item.meetingName == "Selected meeting")
            #expect(item.meetingDescription == "Overview description")
            #expect(item.projectName == "Acme/Platform")
            #expect(item.calendarEvent?.title == "Calendar title")
            #expect(item.hasSummary)
            #expect(item.tags == [TagInfo(name: "Planning", colorHex: "#123456")])
        }

        @Test
        func fetchesMeetingDescriptionForHoverWithinWorkspace() throws {
            let fixture = try MeetingSidebarRepositoryFixture()
            let meetingID = try fixture.manager.dbQueue.write { db in
                try fixture.insertMeeting(
                    name: "Hover meeting",
                    description: "Hover description",
                    in: db
                )
            }

            let description = try fixture.manager.dbQueue.read { db in
                try SearchQueryService.fetchMeetingDescription(
                    id: meetingID,
                    workspaceId: fixture.workspace.id,
                    in: db
                )
            }
            let outsideWorkspace = try fixture.manager.dbQueue.read { db in
                try SearchQueryService.fetchMeetingDescription(
                    id: meetingID,
                    workspaceId: UUID.v7(),
                    in: db
                )
            }

            #expect(description == "Hover description")
            #expect(outsideWorkspace == nil)
        }

        @Test
        func fetchesRequestedSidebarItemOutsideMaterializedPages() throws {
            let fixture = try MeetingSidebarRepositoryFixture()
            let meetingID = try fixture.manager.dbQueue.write { db in
                try fixture.insertMeeting(name: "Uncached meeting", in: db)
            }

            let items = try fixture.manager.dbQueue.read { db in
                try SearchQueryService.fetchMeetingSidebarItems(
                    ids: [meetingID],
                    workspaceId: fixture.workspace.id,
                    in: db
                )
            }

            #expect(items.map(\.id) == [meetingID])
            #expect(items.first?.meetingName == "Uncached meeting")
        }

        @Test
        func fetchesLightweightMeetingReferencesForOneWorkspace() throws {
            let fixture = try MeetingSidebarRepositoryFixture()
            let start = Date(timeIntervalSince1970: 1_800_000_000)
            let unrecordedID = try fixture.manager.dbQueue.write { db in
                try fixture.insertMeeting(name: "Unrecorded", createdAt: start.addingTimeInterval(1), in: db)
            }
            let recordedID = try fixture.manager.dbQueue.write { db in
                try fixture.insertMeeting(
                    name: "   ",
                    createdAt: start,
                    recordingStartedAt: start.addingTimeInterval(2),
                    in: db
                )
            }

            let references = try fixture.manager.dbQueue.read { db in
                try SearchQueryService.fetchMeetingReferences(workspaceId: fixture.workspace.id, in: db)
            }

            #expect(references.map(\.id) == [recordedID, unrecordedID])
            #expect(references.map(\.name) == [L10n.newMeeting, "Unrecorded"])
            #expect(references.map(\.recordingStartedAt) == [start.addingTimeInterval(2), start.addingTimeInterval(1)])
        }

        @Test
        func fetchesFiveRecentMeetingsPerProjectAndUnassigned() throws {
            let fixture = try MeetingSidebarRepositoryFixture()
            let start = Date(timeIntervalSince1970: 1_800_000_000)
            let projectID = try fixture.manager.dbQueue.write { db in
                let projectID = try fixture.insertProject(name: "Project", in: db)
                for index in 0 ..< 7 {
                    _ = try fixture.insertMeeting(
                        name: "Project \(index)",
                        projectId: projectID,
                        createdAt: start.addingTimeInterval(TimeInterval(index)),
                        in: db
                    )
                }
                for index in 0 ..< 2 {
                    _ = try fixture.insertMeeting(
                        name: "Unassigned \(index)",
                        createdAt: start.addingTimeInterval(TimeInterval(index)),
                        in: db
                    )
                }
                return projectID
            }

            let projection = try fixture.manager.dbQueue.read { db in
                try SearchQueryService.fetchMeetingProjectProjection(
                    workspaceId: fixture.workspace.id,
                    recentLimit: 5,
                    totalLimit: SidebarViewModel.maximumVisibleMeetings,
                    in: db
                )
            }

            #expect(projection.itemsByKey[.project(projectID)]?.map(\.meetingName) == [
                "Project 6", "Project 5", "Project 4", "Project 3", "Project 2",
            ])
            #expect(projection.hasMoreKeys.contains(.project(projectID)))
            #expect(projection.itemsByKey[.unassigned]?.map(\.meetingName) == ["Unassigned 1", "Unassigned 0"])
        }

        @Test(arguments: [false, true], [10, 100])
        func preservesExpandedProjectLimitsAndGlobalTruncation(expandUnassigned: Bool, totalLimit: Int) throws {
            let fixture = try MeetingSidebarRepositoryFixture()
            let start = Date(timeIntervalSince1970: 1_800_000_000)
            let (expandedID, defaultID) = try fixture.manager.dbQueue.write { db in
                let expandedID = try fixture.insertProject(name: "Expanded", in: db)
                let defaultID = try fixture.insertProject(name: "Default", in: db)
                _ = try fixture.insertProject(name: "Empty", in: db)
                for index in 0 ..< 8 {
                    _ = try fixture.insertMeeting(
                        name: "Expanded \(index)", projectId: expandedID,
                        createdAt: start.addingTimeInterval(TimeInterval(index)),
                        recordingStartedAt: start.addingTimeInterval(TimeInterval(207 - index)), in: db
                    )
                }
                for index in 0 ..< 5 {
                    _ = try fixture.insertMeeting(
                        name: "Default \(index)", projectId: defaultID,
                        createdAt: start.addingTimeInterval(TimeInterval(100 + index)), in: db
                    )
                }
                for index in 0 ..< 7 {
                    _ = try fixture.insertMeeting(
                        name: "Unassigned \(index)", createdAt: start.addingTimeInterval(TimeInterval(index)), in: db
                    )
                }
                let otherWorkspace = WorkspaceRecord(id: .v7(), path: nil, name: "Other", createdAt: start, lastOpenedAt: start)
                try otherWorkspace.insert(db)
                try MeetingRecord(
                    id: .v7(), workspaceId: otherWorkspace.id, name: "Other workspace",
                    createdAt: start.addingTimeInterval(1000), updatedAt: start
                ).insert(db)
                return (expandedID, defaultID)
            }
            var expandedLimits: [MeetingProjectKey: Int] = [.project(expandedID): 7]
            if expandUnassigned { expandedLimits[.unassigned] = 7 }
            let projection = try fixture.manager.dbQueue.read { db in
                try SearchQueryService.fetchMeetingProjectProjection(
                    workspaceId: fixture.workspace.id, recentLimit: 5, expandedLimits: expandedLimits,
                    totalLimit: totalLimit, in: db
                )
            }

            #expect(projection.itemsByKey[.project(expandedID)]?.map(\.meetingName) == (0 ..< 7).map { "Expanded \($0)" })
            let expectedDefaultNames = (0 ..< 5).reversed().prefix(totalLimit == 10 ? 3 : 5).map { "Default \($0)" }
            #expect(projection.itemsByKey[.project(defaultID)]?.map(\.meetingName) == expectedDefaultNames)
            #expect(projection.unassignedMeetingCount == 7)
            if totalLimit == 10 {
                #expect(projection.itemsByKey.count == 2)
                #expect(projection.hasMoreKeys == [.project(expandedID)])
                #expect(projection.truncatedKeys == [.project(defaultID)])
                #expect(projection.isLimited)
            } else {
                #expect(projection.itemsByKey.count == 3)
                let unassignedNames = (0 ..< 7).reversed().prefix(expandUnassigned ? 7 : 5).map { "Unassigned \($0)" }
                #expect(projection.itemsByKey[.unassigned]?.map(\.meetingName) == unassignedNames)
                #expect(projection.hasMoreKeys == (expandUnassigned ? [.project(expandedID)] : [.project(expandedID), .unassigned]))
                #expect(projection.truncatedKeys.isEmpty)
                #expect(!projection.isLimited)
            }
        }

        @Test(arguments: [false, true])
        func seeksProjectProjectionCandidatesByIndex(expanded: Bool) throws {
            let fixture = try MeetingSidebarRepositoryFixture()
            let projectID = try fixture.manager.dbQueue.write { db in
                let projectID = try fixture.insertProject(name: "Project", in: db)
                for key in [projectID, nil] {
                    try db.execute(sql: """
                    WITH RECURSIVE numbers(n) AS (VALUES(1) UNION ALL SELECT n + 1 FROM numbers WHERE n < 1000)
                    INSERT INTO meetings(id, workspace_id, projectId, name, createdAt, updatedAt)
                    SELECT randomblob(16), ?, ?, 'Meeting', datetime('2026-01-01', '+' || n || ' seconds'), '2026-01-01'
                    FROM numbers
                    """, arguments: [fixture.workspace.id, key])
                }
                return projectID
            }
            let queries = Mutex<[String]>([])
            fixture.manager.dbQueue.writer.writeWithoutTransaction { db in
                db.trace { event in queries.withLock { $0.append(event.expandedDescription) } }
            }
            _ = try fixture.manager.dbQueue.read { db in
                try SearchQueryService.fetchMeetingProjectProjection(
                    workspaceId: fixture.workspace.id, recentLimit: 5,
                    expandedLimits: expanded ? [.project(projectID): 15, .unassigned: 10] : [:],
                    totalLimit: 500, in: db
                )
            }
            fixture.manager.dbQueue.writer.writeWithoutTransaction { $0.trace(nil) }
            let sql = try #require(queries.withLock { $0.first { $0.contains("ROW_NUMBER()") } })
            let (plan, steps) = try fixture.manager.dbQueue.read { db in
                let plan = try Row.fetchAll(db, sql: "EXPLAIN QUERY PLAN " + sql).map { $0["detail"] as String }
                let statement = try db.makeStatement(sql: sql)
                _ = try Row.fetchAll(statement)
                return (plan, sqlite3_stmt_status(statement.sqliteStatement, SQLITE_STMTSTATUS_VM_STEP, 0))
            }
            print("Project projection expanded=\(expanded): \(steps) VM steps for 2000 meetings")
            #expect(steps < 10000, "Project candidates must not walk the full meeting history: \(steps)")
            let index = "meetings_on_workspace_id_projectId_recordingStartedAt_createdAt_id"
            let seeks = plan.filter { $0.contains("SEARCH meetings USING COVERING INDEX " + index) && $0.contains("workspace_id=? AND projectId=?") }
            #expect(seeks.count == (expanded ? 3 : 1), Comment(rawValue: plan.joined(separator: " | ")))
            #expect(
                !plan.contains { $0.hasPrefix("SCAN meetings") || $0.hasPrefix("SCAN candidate ") },
                Comment(rawValue: plan.joined(separator: " | "))
            )
        }

        @Test
        func paginatesOneProjectTenMeetingsAtATime() throws {
            let fixture = try MeetingSidebarRepositoryFixture()
            let start = Date(timeIntervalSince1970: 1_800_000_000)
            let projectID = try fixture.manager.dbQueue.write { db in
                let projectID = try fixture.insertProject(name: "Project", in: db)
                for index in 0 ..< 16 {
                    _ = try fixture.insertMeeting(
                        name: "Meeting \(index)",
                        projectId: projectID,
                        createdAt: start.addingTimeInterval(TimeInterval(index)),
                        in: db
                    )
                }
                return projectID
            }
            let firstFive = try fixture.manager.dbQueue.read { db in
                try SearchQueryService.fetchMeetingProjectProjection(
                    workspaceId: fixture.workspace.id,
                    recentLimit: 5,
                    totalLimit: SidebarViewModel.maximumVisibleMeetings,
                    in: db
                ).itemsByKey[.project(projectID)] ?? []
            }
            let page = try fixture.manager.dbQueue.read { db in
                try SearchQueryService.fetchMeetingProjectPage(
                    key: .project(projectID),
                    workspaceId: fixture.workspace.id,
                    after: firstFive.last.map(MeetingSidebarCursor.init),
                    limit: 10,
                    in: db
                )
            }

            #expect(firstFive.count == 5)
            #expect(page.items.count == 10)
            let expectedNames: [String] = (1 ... 10).reversed().map { "Meeting \($0)" }
            #expect(page.items.map(\.meetingName) == expectedNames)
            #expect(page.hasMore)
        }

        @Test
        func capsProjectProjectionAcrossGroups() throws {
            let fixture = try MeetingSidebarRepositoryFixture()
            try fixture.manager.dbQueue.write { db in
                for projectIndex in 0 ..< 101 {
                    let projectID = try fixture.insertProject(name: "Project \(projectIndex)", in: db)
                    for meetingIndex in 0 ..< 6 {
                        _ = try fixture.insertMeeting(
                            name: "Meeting \(projectIndex)-\(meetingIndex)",
                            projectId: projectID,
                            createdAt: Date(timeIntervalSince1970: 1_800_000_000 + TimeInterval(projectIndex * 10 + meetingIndex)),
                            in: db
                        )
                    }
                }
            }

            let projection = try fixture.manager.dbQueue.read { db in
                try SearchQueryService.fetchMeetingProjectProjection(
                    workspaceId: fixture.workspace.id,
                    recentLimit: 5,
                    totalLimit: SidebarViewModel.maximumVisibleMeetings,
                    in: db
                )
            }

            #expect(projection.itemsByKey.values.reduce(0) { $0 + $1.count } == SidebarViewModel.maximumVisibleMeetings)
            #expect(projection.isLimited)
        }

        @Test
        func fetchesProjectAndDirectChildMeetingsWithinHalfOpenDateRange() throws {
            let fixture = try MeetingSidebarRepositoryFixture()
            let start = Date(timeIntervalSince1970: 1_800_000_000)
            let end = start.addingTimeInterval(100)
            let values = try fixture.manager.dbQueue.write { db in
                let rootID = try fixture.insertProject(name: "Root", in: db)
                let childID = try fixture.insertProject(name: "Child", parentID: rootID, in: db)
                let otherID = try fixture.insertProject(name: "Other", in: db)
                _ = try fixture.insertMeeting(name: "Root", projectId: rootID, createdAt: start, in: db)
                _ = try fixture.insertMeeting(name: "Child", projectId: childID, createdAt: end.addingTimeInterval(-1), in: db)
                _ = try fixture.insertMeeting(name: "Excluded end", projectId: rootID, createdAt: end, in: db)
                _ = try fixture.insertMeeting(name: "Other", projectId: otherID, createdAt: start, in: db)
                return (rootID, childID)
            }

            let page = try fixture.manager.dbQueue.read { db in
                try SearchQueryService.fetchProjectHierarchyMeetingPage(
                    projectIds: [values.0, values.1],
                    workspaceId: fixture.workspace.id,
                    dateInterval: DateInterval(start: start, end: end),
                    limit: 50,
                    in: db
                )
            }

            #expect(page.items.map(\.meetingName) == ["Child", "Root"])
            #expect(page.items.map(\.projectName) == ["Root/Child", "Root"])
            #expect(!page.hasMore)
        }

        @Test
        func chronologicalSearchContinuesAcrossEqualDatesWithinTheProjectHierarchy() async throws {
            let fixture = try MeetingSidebarRepositoryFixture()
            let date = Date(timeIntervalSince1970: 1_800_000_000)
            let root = try await fixture.manager.dbQueue.write { db in
                let root = try fixture.insertProject(name: "Root", in: db)
                let child = try fixture.insertProject(name: "Child", parentID: root, in: db)
                _ = try fixture.insertMeeting(name: "A", projectId: child, createdAt: date, in: db)
                _ = try fixture.insertMeeting(name: "B", projectId: root, createdAt: date, in: db)
                _ = try fixture.insertMeeting(name: "Other", createdAt: date, in: db)
                return root
            }
            let criteria = MeetingSearchCriteria(projectIDs: [root], startDate: date)
            let first = try await SearchQueryService.searchMeetingSidebarPage(
                workspaceId: fixture.workspace.id, criteria: criteria, limit: 1, dbQueue: fixture.manager.dbQueue
            )
            let cursor = try #require(first.nextCursor)
            let second = try await SearchQueryService.searchMeetingSidebarPage(
                workspaceId: fixture.workspace.id, criteria: criteria, after: cursor, limit: 1, dbQueue: fixture.manager.dbQueue
            )

            #expect(first.hasMore)
            #expect(!second.hasMore)
            #expect(second.nextCursor != nil)
            let items = first.items + second.items
            #expect(items.count == 2)
            #expect(Set(items.map(\.meetingName)) == ["A", "B"])
            #expect(Set(items.compactMap(\.projectName)) == ["Root", "Root/Child"])
            #expect(items.map(\.id) == items.map(\.id).sorted { $0.uuidString > $1.uuidString })
            #expect((first.groups + second.groups).flatMap(\.meetings) == items)
        }

        @Test
        func capsProjectHierarchyMeetingPage() throws {
            let fixture = try MeetingSidebarRepositoryFixture()
            let projectID = try fixture.manager.dbQueue.write { db in
                let projectID = try fixture.insertProject(name: "Project", in: db)
                for index in 0 ... SidebarViewModel.maximumVisibleMeetings {
                    _ = try fixture.insertMeeting(
                        name: "Meeting \(index)",
                        projectId: projectID,
                        createdAt: Date(timeIntervalSince1970: TimeInterval(index)),
                        in: db
                    )
                }
                return projectID
            }

            let page = try fixture.manager.dbQueue.read { db in
                try SearchQueryService.fetchProjectHierarchyMeetingPage(
                    projectIds: [projectID],
                    workspaceId: fixture.workspace.id,
                    limit: SidebarViewModel.maximumVisibleMeetings,
                    in: db
                )
            }

            #expect(page.items.count == SidebarViewModel.maximumVisibleMeetings)
            #expect(page.hasMore)
        }
    }

    private struct MeetingSidebarRepositoryFixture {
        let manager: AppDatabaseManager
        let searchIndexer: BackgroundJobWorker
        let workspace: WorkspaceRecord

        init() throws {
            manager = try AppDatabaseManager(path: ":memory:")
            searchIndexer = BackgroundJobWorker(
                dbQueue: manager.dataStore,
                screenshotAnalyzer: ScreenshotAnalysisService(runtime: TestPiRuntime { _ in TestPiTransport() }.service)
            )
            workspace = WorkspaceRecord(
                id: .v7(),
                path: "/tmp/sidebar-repository-tests",
                name: "Test",
                createdAt: .now,
                lastOpenedAt: .now
            )
            try manager.dbQueue.write { db in
                try workspace.insert(db)
            }
        }

        func insertSearchFixtures() throws -> SidebarSearchFixtureIDs {
            try manager.dbQueue.write { db in
                let otherWorkspace = WorkspaceRecord(
                    id: .v7(),
                    path: "/tmp/sidebar-repository-other-workspace",
                    name: "Other",
                    createdAt: .now,
                    lastOpenedAt: .now
                )
                try otherWorkspace.insert(db)
                let titleID = try insertMeeting(name: "Quarterly Plan", in: db)
                let descriptionID = try insertMeeting(
                    name: "Description match",
                    description: String(repeating: "Introductory context. ", count: 12) + "Discuss the budget forecast",
                    in: db
                )
                let childProjectID = try insertNestedProject(childName: "Zephyr", in: db)
                let projectID = try insertMeeting(name: "Project match", projectId: childProjectID, in: db)
                let calendarKey = try insertCalendarEvent(
                    title: "Launch Review",
                    uid: "sidebar-search@example.com",
                    in: db
                )
                let calendarID = try insertMeeting(name: "Calendar match", calendarKey: calendarKey, in: db)
                let tagID = try insertMeeting(name: "Tag match", in: db)
                try attachTag(name: "Important Customer", colorHex: "#808080", to: tagID, in: db)
                try insertTranscriptOnlyMeeting(text: "verbatimneedle", in: db)
                let literalID = try insertMeeting(name: "Status 100%_ready", in: db)
                let localizedID = try insertMeeting(name: "Résumé review", in: db)
                let separatorTagID = try insertMeeting(name: "Separator tag match", in: db)
                try attachTag(
                    name: "Special\u{1E}Priority\u{1F}Tag",
                    colorHex: "#112233",
                    to: separatorTagID,
                    in: db
                )
                try insertOtherWorkspaceTitleMeeting(workspaceId: otherWorkspace.id, in: db)
                return SidebarSearchFixtureIDs(
                    title: titleID,
                    description: descriptionID,
                    project: projectID,
                    calendar: calendarID,
                    tag: tagID,
                    literal: literalID,
                    localized: localizedID,
                    separatorTag: separatorTagID
                )
            }
        }

        func insertSelectedDetailFixture() throws -> UUID {
            try manager.dbQueue.write { db in
                let projectID = try insertNestedProject(childName: "Platform", in: db)
                let calendarKey = try insertCalendarEvent(
                    title: "Calendar title",
                    uid: "selected-overview@example.com",
                    in: db
                )
                let meetingID = try insertMeeting(
                    name: "Selected meeting",
                    description: "Overview description",
                    projectId: projectID,
                    calendarKey: calendarKey,
                    in: db
                )
                try SummaryContent(
                    meetingId: meetingID,
                    title: "Summary",
                    document: "{}",
                    createdAt: .now
                ).insert(db)
                try attachTag(name: "Planning", colorHex: "#123456", to: meetingID, in: db)
                return meetingID
            }
        }

        func insertAdvancedSearchFixtures(
            startDate: Date,
            endDate: Date
        ) throws -> AdvancedSearchFixtureValues {
            try manager.dbQueue.write { db in
                let rootID = try insertProject(name: "Root", type: .customer, in: db)
                let childID = try insertProject(name: "Child", parentID: rootID, in: db)
                let otherID = try insertProject(name: "Other", type: .internal, in: db)
                let planningTagID = try insertTag(name: "Planning", colorHex: "#123456", in: db)
                let reviewTagID = try insertTag(name: "Review", colorHex: "#654321", in: db)
                let included = try insertMeeting(
                    name: "Needle included",
                    projectId: childID,
                    createdAt: startDate,
                    in: db
                )
                let wrongTag = try insertMeeting(
                    name: "Needle wrong tag",
                    projectId: childID,
                    createdAt: startDate.addingTimeInterval(1),
                    in: db
                )
                let wrongProject = try insertMeeting(
                    name: "Needle wrong project",
                    projectId: otherID,
                    createdAt: startDate.addingTimeInterval(2),
                    in: db
                )
                let excludedEnd = try insertMeeting(
                    name: "Needle excluded end",
                    projectId: childID,
                    createdAt: endDate,
                    in: db
                )
                try attachTag(id: planningTagID, to: included, in: db)
                try attachTag(id: reviewTagID, to: wrongTag, in: db)
                try attachTag(id: planningTagID, to: wrongProject, in: db)
                try attachTag(id: planningTagID, to: excludedEnd, in: db)
                return AdvancedSearchFixtureValues(
                    projectID: rootID,
                    tagID: planningTagID,
                    meetingID: included
                )
            }
        }

        func insertMeeting(
            name: String,
            description: String = "",
            projectId: UUID? = nil,
            createdAt: Date = .now,
            recordingStartedAt: Date? = nil,
            calendarKey: CalendarEventKey? = nil,
            in db: Database
        ) throws -> UUID {
            let id = UUID.v7()
            try MeetingRecord(
                id: id,
                workspaceId: workspace.id,
                projectId: projectId,
                name: name,
                description: description,
                createdAt: createdAt,
                updatedAt: createdAt,
                recordingStartedAt: recordingStartedAt,
                calendarEventIcalUid: calendarKey?.icalUid,
                calendarEventRecurrenceId: calendarKey?.recurrenceId
            ).insert(db)
            return id
        }

        func resultIDs(query: String) async throws -> Set<UUID> {
            try await Set(SearchQueryService.searchMeetingSidebarPage(
                workspaceId: workspace.id,
                query: query,
                limit: 50,
                dbQueue: manager.dbQueue
            ).items.map(\.id))
        }

        private func insertNestedProject(childName: String, in db: Database) throws -> UUID {
            let root = ProjectRecord(
                id: .v7(),
                workspaceId: workspace.id,
                parentProjectId: nil,
                name: "Acme",
                createdAt: .now,
                projectType: .customer
            )
            let child = ProjectRecord(
                id: .v7(),
                workspaceId: workspace.id,
                parentProjectId: root.id,
                name: childName,
                createdAt: .now,
                projectType: nil
            )
            try root.insert(db)
            try child.insert(db)
            return child.id
        }

        func insertProject(
            name: String,
            parentID: UUID? = nil,
            description: String = "",
            type: ProjectType? = nil,
            in db: Database
        ) throws -> UUID {
            let project = ProjectRecord(
                id: .v7(),
                workspaceId: workspace.id,
                parentProjectId: parentID,
                name: name,
                createdAt: .now,
                description: description,
                projectType: parentID == nil ? type ?? .undefined : nil
            )
            try project.insert(db)
            return project.id
        }

        private func insertTag(name: String, colorHex: String, in db: Database) throws -> Int64 {
            try TagRecord(name: name, colorHex: colorHex, createdAt: .now).insert(db)
            return db.lastInsertedRowID
        }

        private func attachTag(id: Int64, to meetingID: UUID, in db: Database) throws {
            try MeetingTagRecord(meetingId: meetingID, tagId: id).insert(db)
        }

        private func insertCalendarEvent(
            title: String,
            uid: String,
            in db: Database
        ) throws -> CalendarEventKey {
            let key = CalendarEventKey(
                icalUid: uid,
                recurrenceId: ICalendarRecurrenceID.singleEvent
            )
            try CalendarEventRecord.upsert(
                event: calendarEvent(title: title, key: key),
                now: .now,
                in: db
            )
            return key
        }

        private func attachTag(
            name: String,
            colorHex: String,
            to meetingID: UUID,
            in db: Database
        ) throws {
            try TagRecord(name: name, colorHex: colorHex, createdAt: .now).insert(db)
            let fetchedTagID = try Int64.fetchOne(
                db,
                sql: "SELECT id FROM tags WHERE name = ?",
                arguments: [name]
            )
            let tagID = try #require(fetchedTagID)
            try MeetingTagRecord(meetingId: meetingID, tagId: tagID).insert(db)
        }

        private func insertTranscriptOnlyMeeting(text: String, in db: Database) throws {
            let meetingID = try insertMeeting(name: "Transcript only", in: db)
            try TranscriptContent(
                id: .v7(),
                meetingId: meetingID,
                startTime: .now,
                text: text,
                translatedText: nil,
                isConfirmed: true
            ).insert(db)
        }

        private func insertOtherWorkspaceTitleMeeting(workspaceId: UUID, in db: Database) throws {
            try MeetingRecord(
                id: .v7(),
                workspaceId: workspaceId,
                projectId: nil,
                name: "Quarterly Plan",
                createdAt: .now,
                updatedAt: .now
            ).insert(db)
        }

        func calendarEvent(title: String, key: CalendarEventKey) -> CalendarEvent {
            let start = Date(timeIntervalSince1970: 1_800_000_000)
            return CalendarEvent(
                id: "calendar::\(key.recurrenceId)",
                calendarID: "primary",
                calendarName: "Primary",
                calendarColorHex: nil,
                platformId: key.recurrenceId,
                title: title,
                description: "Calendar description",
                icalUid: key.icalUid,
                recurrenceId: key.recurrenceId,
                startDate: start,
                endDate: start.addingTimeInterval(3600),
                isAllDay: false,
                conferenceURI: nil
            )
        }
    }

    private struct SidebarSearchFixtureIDs {
        let title: UUID
        let description: UUID
        let project: UUID
        let calendar: UUID
        let tag: UUID
        let literal: UUID
        let localized: UUID
        let separatorTag: UUID
    }

    private struct AdvancedSearchFixtureValues {
        let projectID: UUID
        let tagID: Int64
        let meetingID: UUID
    }
#endif
