import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB
@testable import Dahlia
@testable import DahliaAI
@testable import DahliaDomain
@testable import DahliaUI

#if canImport(Testing)
    import Testing

    @MainActor
    @Suite(.serialized)

    struct SidebarViewModelMeetingListTests {
        private let testSettingsFixture: SettingsCatalogFixture
        private var testSettings: AppSettings { testSettingsFixture.settings }

        init() throws { testSettingsFixture = try SettingsCatalogFixture() }

        @Test(.timeLimit(.minutes(1)))
        func loadsMeetingsInFiftyItemBatches() async throws {
            let fixture = try SidebarViewModelMeetingListFixture()
            defer {
                fixture.stop()
            }
            try await fixture.manager.dbQueue.write { db in
                for index in 0 ..< 51 {
                    try MeetingRecord(
                        id: .v7(),
                        workspaceId: fixture.workspace.id,
                        projectId: nil,
                        name: "Meeting \(index)",
                        createdAt: Date(timeIntervalSince1970: 1_800_000_000 + TimeInterval(index)),
                        updatedAt: .now
                    ).insert(db)
                }
            }
            let viewModel = fixture.makeViewModel()
            defer {
                viewModel.setAppDatabase(nil)
            }

            #expect(await waitUntil {
                viewModel.isMeetingListLoaded && viewModel.meetingSidebarItems.count == 50
            })
            #expect(viewModel.hasMoreMeetings)

            viewModel.loadMoreDisplayedMeetings()

            #expect(viewModel.isMeetingListLoadingMore)
            #expect(await waitUntil {
                viewModel.meetingSidebarItems.count == 51 && !viewModel.isMeetingListLoadingMore
            })
            #expect(!viewModel.hasMoreMeetings)
        }

        @Test
        func refreshingWorkspaceFilesystemServicesKeepsMeetingSelection() throws {
            let fixture = try SidebarViewModelMeetingListFixture()
            defer { fixture.stop() }
            let viewModel = fixture.makeViewModel()
            defer { viewModel.setAppDatabase(nil) }
            let meetingID = UUID.v7()
            viewModel.selectedMeetingIds = [meetingID]
            var pathlessWorkspace = fixture.workspace
            pathlessWorkspace.path = nil

            viewModel.refreshCurrentWorkspaceFilesystemServices(pathlessWorkspace)

            #expect(viewModel.selectedMeetingIds == [meetingID])
        }

        @Test(.timeLimit(.minutes(1)))
        func refreshesMeetingRowsLoadedAfterInitialPage() async throws {
            let fixture = try SidebarViewModelMeetingListFixture()
            defer {
                fixture.stop()
            }
            let olderMeetingID = UUID.v7()
            let start = Date(timeIntervalSince1970: 1_800_000_000)
            try await fixture.manager.dbQueue.write { db in
                try MeetingRecord(
                    id: olderMeetingID,
                    workspaceId: fixture.workspace.id,
                    projectId: nil,
                    name: "Older meeting",
                    createdAt: start,
                    updatedAt: start
                ).insert(db)
                for index in 1 ... 50 {
                    try insertMeeting(
                        workspaceId: fixture.workspace.id,
                        name: "Meeting \(index)",
                        createdAt: start.addingTimeInterval(TimeInterval(index)),
                        in: db
                    )
                }
            }
            let viewModel = fixture.makeViewModel()
            defer {
                viewModel.setAppDatabase(nil)
            }
            #expect(await waitUntil { viewModel.meetingSidebarItems.count == 50 })

            viewModel.loadMoreDisplayedMeetings()
            #expect(await waitUntil {
                viewModel.meetingSidebarItems.count == 51 && !viewModel.isMeetingListLoadingMore
            })

            try await fixture.manager.dbQueue.write { db in
                try db.execute(
                    sql: """
                    UPDATE meetings
                    SET status = ?, duration = ?
                    WHERE id = ?
                    """,
                    arguments: [MeetingStatus.ready, 42.0, olderMeetingID]
                )
            }

            #expect(await waitUntil {
                let item = viewModel.meetingSidebarItems.first { $0.id == olderMeetingID }
                return item?.status == .ready && item?.duration == 42
            })
        }

        @Test(.timeLimit(.minutes(1)))
        func debouncesSearchAndExcludesTranscriptMatches() async throws {
            let fixture = try SidebarViewModelMeetingListFixture()
            defer {
                fixture.stop()
            }
            let metadataMeetingID = UUID.v7()
            let transcriptOnlyMeetingID = UUID.v7()
            try await fixture.manager.dbQueue.write { db in
                try MeetingRecord(
                    id: metadataMeetingID,
                    workspaceId: fixture.workspace.id,
                    projectId: nil,
                    name: "Needle planning",
                    createdAt: .now,
                    updatedAt: .now
                ).insert(db)
                try MeetingRecord(
                    id: transcriptOnlyMeetingID,
                    workspaceId: fixture.workspace.id,
                    projectId: nil,
                    name: "Transcript only",
                    createdAt: .now.addingTimeInterval(-1),
                    updatedAt: .now
                ).insert(db)
                try TranscriptContent(
                    id: .v7(),
                    meetingId: transcriptOnlyMeetingID,
                    startTime: .now,
                    text: "Needle",
                    translatedText: nil,
                    isConfirmed: true
                ).insert(db)
            }
            await fixture.searchIndexer.drain()
            let viewModel = fixture.makeViewModel()
            defer {
                viewModel.setAppDatabase(nil)
            }
            #expect(await waitUntil { viewModel.isMeetingListLoaded })

            viewModel.updateMeetingSearchQuery("Needle")

            #expect(viewModel.isSearchingMeetings)
            #expect(!viewModel.isMeetingSearchLoaded)
            #expect(await waitUntil {
                viewModel.isMeetingSearchLoaded
                    && viewModel.meetingSearchItems.map(\.id) == [metadataMeetingID]
            })

            viewModel.updateMeetingSearchQuery("")

            #expect(!viewModel.isSearchingMeetings)
            #expect(viewModel.displayedMeetingItems.count == 2)
        }

        @Test(.timeLimit(.minutes(1)))
        func searchesBeyondInitialPageAndPaginatesMatches() async throws {
            let fixture = try SidebarViewModelMeetingListFixture()
            defer {
                fixture.stop()
            }
            let start = Date(timeIntervalSince1970: 1_800_000_000)
            try await fixture.manager.dbQueue.write { db in
                for index in 0 ..< 51 {
                    try insertMeeting(
                        workspaceId: fixture.workspace.id,
                        name: "Needle \(index)",
                        createdAt: start.addingTimeInterval(TimeInterval(index)),
                        in: db
                    )
                }
                for index in 0 ..< 60 {
                    try insertMeeting(
                        workspaceId: fixture.workspace.id,
                        name: "Recent \(index)",
                        createdAt: start.addingTimeInterval(1000 + TimeInterval(index)),
                        in: db
                    )
                }
            }
            await fixture.searchIndexer.drain()
            let viewModel = fixture.makeViewModel()
            defer {
                viewModel.setAppDatabase(nil)
            }
            #expect(await waitUntil {
                viewModel.meetingSidebarItems.count == 50 && viewModel.searchIndexRevision > 0
            })
            #expect(viewModel.searchIndexRefreshTask == nil)

            viewModel.updateMeetingSearchQuery("Needle")

            #expect(await waitUntil {
                viewModel.isMeetingSearchLoaded
                    && viewModel.meetingSearchItems.count == 50
                    && viewModel.hasMoreMeetingSearchResults
            })

            viewModel.loadMoreDisplayedMeetings()

            #expect(await waitUntil {
                viewModel.meetingSearchItems.count == 51
                    && !viewModel.isMeetingSearchLoadingMore
            })
            #expect(!viewModel.hasMoreMeetingSearchResults)
            #expect(viewModel.meetingSearchItems.count == 51)
            #expect(!viewModel.hasMoreMeetingSearchResults)
        }

        @Test(.timeLimit(.minutes(1)))
        func rankingChangeRestartsMeetingSearchPagination() async throws {
            let originalPolicy = testSettings.meetingSearchRankingPolicy
            defer { testSettings.meetingSearchRankingPolicy = originalPolicy }
            testSettings.meetingSearchRankingPolicy = .standard
            let fixture = try SidebarViewModelMeetingListFixture()
            defer { fixture.stop() }
            try await fixture.manager.dbQueue.write { db in
                for index in 0 ... SidebarViewModel.meetingPageSize {
                    try insertMeeting(
                        workspaceId: fixture.workspace.id,
                        name: "Needle \(index)",
                        createdAt: Date(timeIntervalSince1970: 1_800_000_000 + TimeInterval(index)),
                        in: db
                    )
                }
            }
            await fixture.searchIndexer.drain()
            let viewModel = fixture.makeViewModel(settings: testSettings)
            defer { viewModel.setAppDatabase(nil) }
            #expect(await waitUntil { viewModel.searchIndexRevision > 0 })

            viewModel.updateMeetingSearchQuery("Needle")
            #expect(await waitUntil {
                viewModel.isMeetingSearchLoaded
                    && viewModel.meetingSearchItems.count == SidebarViewModel.meetingPageSize
                    && viewModel.hasMoreMeetingSearchResults
            })

            testSettings.meetingSearchRankingPolicy = .standard.settingWeight(3, for: .summary)
            viewModel.loadMoreDisplayedMeetings()

            #expect(await waitUntil { !viewModel.isMeetingSearchLoadingMore })
            #expect(viewModel.meetingSearchItems.count == SidebarViewModel.meetingPageSize)
            #expect(viewModel.hasMoreMeetingSearchResults)
        }

        @Test(.timeLimit(.minutes(1)))
        func rapidSearchChangePublishesOnlyLatestQuery() async throws {
            let fixture = try SidebarViewModelMeetingListFixture()
            defer {
                fixture.stop()
            }
            try await fixture.manager.dbQueue.write { db in
                try insertMeeting(workspaceId: fixture.workspace.id, name: "Alpha planning", in: db)
                try insertMeeting(workspaceId: fixture.workspace.id, name: "Beta planning", in: db)
            }
            await fixture.searchIndexer.drain()
            let viewModel = fixture.makeViewModel()
            defer {
                viewModel.setAppDatabase(nil)
            }
            #expect(await waitUntil { viewModel.isMeetingListLoaded })

            viewModel.updateMeetingSearchQuery("Alpha")
            viewModel.updateMeetingSearchQuery("Beta")

            #expect(await waitUntil {
                viewModel.isMeetingSearchLoaded
                    && viewModel.meetingSearchItems.map(\.meetingName) == ["Beta planning"]
            })
            #expect(viewModel.meetingSearchQuery == "Beta")
        }

        @Test(.timeLimit(.minutes(1)))
        func activeSearchRefreshesWhenTheIndexCatchesUp() async throws {
            let fixture = try SidebarViewModelMeetingListFixture()
            defer {
                fixture.stop()
            }
            let meetingID = UUID.v7()
            try await fixture.manager.dbQueue.write { db in
                try MeetingRecord(
                    id: meetingID,
                    workspaceId: fixture.workspace.id,
                    projectId: nil,
                    name: "Original target",
                    createdAt: .now,
                    updatedAt: .now
                ).insert(db)
            }
            await fixture.searchIndexer.drain()
            let viewModel = fixture.makeViewModel()
            defer {
                viewModel.setAppDatabase(nil)
            }
            #expect(await waitUntil { viewModel.isMeetingListLoaded })
            let initialRevision = try await fixture.manager.dbQueue.read { db in
                try Int.fetchOne(
                    db,
                    sql: "SELECT indexRevision FROM search_index_state WHERE indexKind = 'fts'"
                ) ?? 0
            }
            #expect(await waitUntil(timeout: .seconds(5)) { viewModel.searchIndexRevision == initialRevision })
            viewModel.updateMeetingSearchQuery("Original")
            #expect(await waitUntil(timeout: .seconds(5)) { viewModel.meetingSearchItems.map(\.id) == [meetingID] })

            try await fixture.manager.dbQueue.write { db in
                try db.execute(
                    sql: "UPDATE meetings SET name = ?, updatedAt = ? WHERE id = ?",
                    arguments: ["Renamed target", Date(), meetingID]
                )
            }
            await fixture.searchIndexer.drain()
            let updatedRevision = try await fixture.manager.dbQueue.read { db in
                try Int.fetchOne(
                    db,
                    sql: "SELECT indexRevision FROM search_index_state WHERE indexKind = 'fts'"
                ) ?? 0
            }
            #expect(updatedRevision > initialRevision)
            let currentPage = try await SearchQueryService.searchMeetingSidebarPage(
                workspaceId: fixture.workspace.id,
                query: "Original",
                limit: 20,
                dbQueue: fixture.manager.dbQueue
            )
            #expect(currentPage.items.isEmpty)

            #expect(await waitUntil(timeout: .seconds(5)) {
                viewModel.searchIndexRevision == updatedRevision
            })
            #expect(await waitUntil(timeout: .seconds(5)) {
                viewModel.isMeetingSearchLoaded && viewModel.meetingSearchItems.isEmpty
            })
        }

        @Test(.timeLimit(.minutes(1)))
        func selectedMeetingOutsideInitialPageStaysAvailableAndObservesChanges() async throws {
            let fixture = try SidebarViewModelMeetingListFixture()
            defer {
                fixture.stop()
            }
            let selectedID = UUID.v7()
            let start = Date(timeIntervalSince1970: 1_800_000_000)
            try await fixture.manager.dbQueue.write { db in
                try MeetingRecord(
                    id: selectedID,
                    workspaceId: fixture.workspace.id,
                    projectId: nil,
                    name: "Old meeting",
                    createdAt: start,
                    updatedAt: start
                ).insert(db)
                for index in 1 ... 50 {
                    try insertMeeting(
                        workspaceId: fixture.workspace.id,
                        name: "Meeting \(index)",
                        createdAt: start.addingTimeInterval(TimeInterval(index)),
                        in: db
                    )
                }
            }
            let viewModel = fixture.makeViewModel()
            defer {
                viewModel.setAppDatabase(nil)
            }
            #expect(await waitUntil { viewModel.meetingSidebarItems.count == 50 })

            viewModel.selectMeeting(selectedID)

            #expect(await waitUntil {
                viewModel.selectedMeetingDetail?.meetingId == selectedID
                    && viewModel.selectedMeetingOutsideDisplayedItems?.meetingId == selectedID
            })

            try await MeetingRepository(dbQueue: fixture.manager.dbQueue)
                .renameMeeting(id: selectedID, newName: "Renamed meeting")
            #expect(await waitUntil {
                viewModel.selectedMeetingDetail?.meetingName == "Renamed meeting"
            })

            viewModel.selectedMeetingIds.insert(UUID.v7())
            #expect(viewModel.selectedMeetingDetail == nil)
        }

        @Test(.timeLimit(.minutes(1)))
        func capsMaterializedMeetingListAndDefersChatCatalog() async throws {
            let fixture = try SidebarViewModelMeetingListFixture()
            defer {
                fixture.stop()
            }
            try await fixture.manager.dbQueue.write { db in
                for index in 0 ... SidebarViewModel.maximumVisibleMeetings {
                    try insertMeeting(
                        workspaceId: fixture.workspace.id,
                        name: "Meeting \(index)",
                        createdAt: Date(timeIntervalSince1970: 1_800_000_000 + TimeInterval(index)),
                        in: db
                    )
                }
            }
            let viewModel = fixture.makeViewModel()
            defer {
                viewModel.setAppDatabase(nil)
            }
            #expect(await waitUntil { viewModel.meetingSidebarItems.count == SidebarViewModel.meetingPageSize })
            #expect(viewModel.meetingReferences.isEmpty)
            #expect(!viewModel.isMeetingCatalogRequested)

            while viewModel.hasMoreMeetings {
                viewModel.loadMoreDisplayedMeetings()
                #expect(await waitUntil { !viewModel.isMeetingListLoadingMore })
            }

            #expect(viewModel.meetingSidebarItems.count == SidebarViewModel.maximumVisibleMeetings)
            #expect(viewModel.isMeetingListLimited)

            viewModel.loadMeetingReferencesIfNeeded()

            #expect(await waitUntil {
                viewModel.isMeetingCatalogLoaded
                    && viewModel.meetingReferences.count == SidebarViewModel.maximumVisibleMeetings + 1
            })
        }

        @Test(.timeLimit(.minutes(1)))
        func loadsFiveProjectMeetingsThenTenMore() async throws {
            let fixture = try SidebarViewModelMeetingListFixture()
            defer { fixture.stop() }
            let projectID = UUID.v7()
            let start = Date(timeIntervalSince1970: 1_800_000_000)
            try await fixture.manager.dbQueue.write { db in
                try ProjectRecord(
                    id: projectID,
                    workspaceId: fixture.workspace.id,
                    parentProjectId: nil,
                    name: "Project",
                    createdAt: .now,
                    projectType: .undefined
                ).insert(db)
                for index in 0 ..< 16 {
                    try insertMeeting(
                        workspaceId: fixture.workspace.id,
                        projectId: projectID,
                        name: "Meeting \(index)",
                        createdAt: start.addingTimeInterval(TimeInterval(index)),
                        in: db
                    )
                }
            }
            let viewModel = fixture.makeViewModel()
            defer { viewModel.setAppDatabase(nil) }
            let key = MeetingProjectKey.project(projectID)

            #expect(viewModel.projectMeetingObservation == nil)
            #expect(!viewModel.isProjectMeetingProjectionLoaded)
            viewModel.setProjectMeetingProjectionNeeded(true)
            #expect(await waitUntil {
                viewModel.isProjectMeetingProjectionLoaded
                    && viewModel.projectMeetingItemsByKey[key]?.count == 5
            })

            viewModel.loadMoreProjectMeetings(key: key)

            #expect(await waitUntil {
                viewModel.projectMeetingItemsByKey[key]?.count == 15
                    && !viewModel.projectMeetingLoadingKeys.contains(key)
            })
            #expect(viewModel.projectMeetingHasMoreByKey[key] == true)

            try await fixture.manager.dbQueue.write { db in
                try db.execute(
                    sql: "DELETE FROM meetings WHERE projectId = ? AND name = ?",
                    arguments: [projectID, "Meeting 8"]
                )
            }
            #expect(await waitUntil {
                viewModel.projectMeetingItemsByKey[key]?.count == 15
                    && viewModel.projectMeetingItemsByKey[key]?.contains(where: { $0.meetingName == "Meeting 0" }) == true
                    && viewModel.projectMeetingHasMoreByKey[key] == false
            })

            try await fixture.manager.dbQueue.write { db in
                try db.execute(
                    sql: "DELETE FROM meetings WHERE projectId = ? AND createdAt < ?",
                    arguments: [projectID, start.addingTimeInterval(10)]
                )
            }
            #expect(await waitUntil {
                viewModel.projectMeetingItemsByKey[key]?.count == 6
                    && viewModel.projectMeetingHasMoreByKey[key] == false
            })
        }

        @Test(.timeLimit(.minutes(1)))
        func ordersProjectsByNameAndKeepsUnassignedLast() async throws {
            let fixture = try SidebarViewModelMeetingListFixture()
            defer { fixture.stop() }
            let alphaProjectID = UUID.v7()
            let zuluProjectID = UUID.v7()
            let now = Date.now
            try await fixture.manager.dbQueue.write { db in
                try ProjectRecord(
                    id: alphaProjectID,
                    workspaceId: fixture.workspace.id,
                    parentProjectId: nil,
                    name: "Alpha",
                    createdAt: now,
                    projectType: .undefined
                ).insert(db)
                try ProjectRecord(
                    id: zuluProjectID,
                    workspaceId: fixture.workspace.id,
                    parentProjectId: nil,
                    name: "Zulu",
                    createdAt: now,
                    projectType: .undefined
                ).insert(db)
                try insertMeeting(
                    workspaceId: fixture.workspace.id,
                    projectId: alphaProjectID,
                    name: "Alpha meeting",
                    createdAt: now.addingTimeInterval(-60),
                    in: db
                )
                try insertMeeting(
                    workspaceId: fixture.workspace.id,
                    projectId: zuluProjectID,
                    name: "Zulu newest",
                    createdAt: now,
                    in: db
                )
                try insertMeeting(
                    workspaceId: fixture.workspace.id,
                    name: "Newer unassigned meeting",
                    createdAt: now.addingTimeInterval(60),
                    in: db
                )
            }
            let viewModel = fixture.makeViewModel()
            defer { viewModel.setAppDatabase(nil) }
            viewModel.setProjectMeetingProjectionNeeded(true)

            #expect(await waitUntil {
                viewModel.isProjectMeetingProjectionLoaded
                    && viewModel.isProjectCatalogLoaded
                    && viewModel.projectMeetingGroups.count == 3
            })
            #expect(viewModel.projectMeetingGroups.map(\.key) == [
                .project(alphaProjectID), .project(zuluProjectID), .unassigned,
            ])
        }

        @Test(.timeLimit(.minutes(1)))
        func capsProjectMeetingsAtFiveHundred() async throws {
            let fixture = try SidebarViewModelMeetingListFixture()
            defer { fixture.stop() }
            let projectID = UUID.v7()
            try await fixture.manager.dbQueue.write { db in
                try ProjectRecord(
                    id: projectID,
                    workspaceId: fixture.workspace.id,
                    parentProjectId: nil,
                    name: "Project",
                    createdAt: .now,
                    projectType: .undefined
                ).insert(db)
                for index in 0 ... SidebarViewModel.maximumVisibleMeetings {
                    try insertMeeting(
                        workspaceId: fixture.workspace.id,
                        projectId: projectID,
                        name: "Meeting \(index)",
                        createdAt: Date(timeIntervalSince1970: 1_800_000_000 + TimeInterval(index)),
                        in: db
                    )
                }
            }
            let viewModel = fixture.makeViewModel()
            defer { viewModel.setAppDatabase(nil) }
            let key = MeetingProjectKey.project(projectID)
            viewModel.setProjectMeetingProjectionNeeded(true)
            #expect(await waitUntil { viewModel.isProjectMeetingProjectionLoaded })

            let loaded = try await fixture.manager.dbQueue.read { db in
                try SearchQueryService.fetchMeetingProjectPage(
                    key: key,
                    workspaceId: fixture.workspace.id,
                    after: nil,
                    limit: SidebarViewModel.maximumVisibleMeetings - 5,
                    in: db
                ).items
            }
            viewModel.projectMeetingItemsByKey[key] = loaded
            viewModel.projectMeetingHasMoreByKey[key] = true
            viewModel.loadMoreProjectMeetings(key: key)

            #expect(await waitUntil {
                !viewModel.projectMeetingLoadingKeys.contains(key)
                    && viewModel.projectMeetingItemsByKey[key]?.count == SidebarViewModel.maximumVisibleMeetings
            })
            #expect(viewModel.projectMeetingLimitedKeys.contains(key))
            #expect(viewModel.projectMeetingHasMoreByKey[key] == false)
        }

        private func waitUntil(
            timeout: Duration = testPollTimeout,
            _ predicate: @MainActor () -> Bool
        ) async -> Bool {
            await pollUntil(timeout: timeout) { predicate() }
        }
    }

    @MainActor
    struct SidebarViewModelMeetingSearchTests {
        @Test(.timeLimit(.minutes(1)))
        func searchesWithFiltersWithoutFreeTextAndClearsThemTogether() async throws {
            let fixture = try SidebarViewModelMeetingListFixture()
            defer {
                fixture.stop()
            }
            let boundary = Date(timeIntervalSince1970: 1_800_000_000)
            let includedID = UUID.v7()
            try await fixture.manager.dbQueue.write { db in
                try MeetingRecord(
                    id: includedID,
                    workspaceId: fixture.workspace.id,
                    projectId: nil,
                    name: "Included",
                    createdAt: boundary,
                    updatedAt: boundary
                ).insert(db)
                try MeetingRecord(
                    id: .v7(),
                    workspaceId: fixture.workspace.id,
                    projectId: nil,
                    name: "Excluded",
                    createdAt: boundary.addingTimeInterval(-1),
                    updatedAt: boundary
                ).insert(db)
            }
            let viewModel = fixture.makeViewModel()
            defer {
                viewModel.setAppDatabase(nil)
            }
            #expect(await waitUntil { viewModel.isMeetingListLoaded })

            viewModel.updateMeetingSearchCriteria(MeetingSearchCriteria(startDate: boundary))

            #expect(viewModel.isSearchingMeetings)
            #expect(await waitUntil {
                viewModel.isMeetingSearchLoaded && viewModel.meetingSearchItems.map(\.id) == [includedID]
            })

            viewModel.updateMeetingSearchCriteria(MeetingSearchCriteria())

            #expect(!viewModel.isSearchingMeetings)
            #expect(viewModel.displayedMeetingItems.count == 2)
        }

        private func waitUntil(
            timeout: Duration = testPollTimeout,
            _ predicate: @MainActor () -> Bool
        ) async -> Bool {
            await pollUntil(timeout: timeout) { predicate() }
        }
    }

    @MainActor
    final class SidebarViewModelMeetingListFixture {
        let manager: AppDatabaseManager
        let searchIndexer: BackgroundJobWorker
        let workspace: WorkspaceRecord

        init() throws {
            manager = try AppDatabaseManager(path: ":memory:")
            searchIndexer = BackgroundJobWorker(
                dbQueue: manager.dataStore,
                screenshotAnalyzer: ScreenshotAnalysisService(runtime: PiRuntimeService())
            )
            let workspaceURL = FileManager.default.temporaryDirectory
                .appending(path: "dahlia-sidebar-view-model-\(UUID.v7())", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: workspaceURL, withIntermediateDirectories: true)
            workspace = WorkspaceRecord(
                id: .v7(),
                path: workspaceURL.path,
                name: "Test",
                createdAt: .now,
                lastOpenedAt: .now
            )
            try manager.dbQueue.write { db in
                try workspace.insert(db)
            }
        }

        func makeViewModel(settings: AppSettings = AppSettings()) -> SidebarViewModel {
            settings.currentWorkspace = workspace
            let viewModel = SidebarViewModel(settings: settings)
            viewModel.setAppDatabase(manager)
            return viewModel
        }

        func stop() {
            if let url = workspace.url {
                try? FileManager.default.removeItem(at: url)
            }
        }
    }

    func insertMeeting(
        id: UUID = .v7(),
        workspaceId: UUID,
        projectId: UUID? = nil,
        name: String,
        createdAt: Date = .now,
        in db: Database
    ) throws {
        try MeetingRecord(
            id: id,
            workspaceId: workspaceId,
            projectId: projectId,
            name: name,
            createdAt: createdAt,
            updatedAt: createdAt
        ).insert(db)
    }
#endif
