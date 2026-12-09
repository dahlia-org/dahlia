import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB
@testable import DahliaAI
@testable import DahliaDomain
@testable import DahliaUI

#if canImport(Testing)
    import Testing

    @MainActor
    @Suite(.serialized)
    struct MainSearchModelTests {
        private let testSettingsFixture: SettingsCatalogFixture
        private var testSettings: AppSettings { testSettingsFixture.settings }

        init() throws { testSettingsFixture = try SettingsCatalogFixture() }

        @Test(.timeLimit(.minutes(1)))
        func chatOnlyResultsAreSelectableAndClearWhenTheQueryChanges() async throws {
            let fixture = try MainSearchModelFixture()
            defer { fixture.stop() }
            let queue = fixture.manager.dbQueue
            let id = UUID.v7().uuidString.lowercased()
            try await Task.detached {
                let store = ChatThreadStore(dbQueue: queue)
                try store.createThread(
                    ChatThreadRecord(
                        id: id,
                        accountID: "local",
                        title: "Chat title",
                        createdAt: .now,
                        updatedAt: .now
                    ),
                    items: [ChatHistoryCodec.user([.text("chatuniqueword")])]
                )
            }.value
            await fixture.searchIndexer.drain()
            let sidebar = fixture.makeSidebarViewModel()
            defer { sidebar.setAppDatabase(nil) }
            let model = MainSearchModel(settings: testSettings)
            model.present(using: sidebar)
            model.inputText = "chatuniqueword"
            model.queryDidChange(using: sidebar)
            #expect(await pollUntil { !model.isLoading && !model.isLoadingChats })
            #expect(model.chats.map(\.id) == [id])
            #expect(model.hasResults)
            #expect(model.resultIDs.contains(.chat(id)))
            model.resultKind = "chat"
            model.moveSelection(by: 1)
            #expect(model.selectedResultID == .chat(id))
            model.inputText = "unmatchedword"
            model.queryDidChange(using: sidebar)
            #expect(model.chats.isEmpty)
            #expect(await pollUntil { !model.isLoading && !model.isLoadingChats })
            #expect(model.chats.isEmpty)
            model.dismiss()
            #expect(model.resultIDs.isEmpty)
        }

        @Test(.timeLimit(.minutes(1)))
        func loadingMoreChatsListsAThreadOnceWhenAnotherMovesBetweenPages() async throws {
            let fixture = try MainSearchModelFixture()
            defer { fixture.stop() }
            let queue = fixture.manager.dbQueue
            let start = Date(timeIntervalSince1970: 1_700_000_000)
            let oldest = try await Task.detached {
                let store = ChatThreadStore(dbQueue: queue)
                var ids: [String] = []
                for index in 0 ..< 27 {
                    let date = start.addingTimeInterval(TimeInterval(index))
                    let id = UUID.v7().uuidString.lowercased()
                    try store.createThread(ChatThreadRecord(
                        id: id, accountID: "local", title: "Chat \(index)", createdAt: date, updatedAt: date
                    ))
                    ids.append(id)
                }
                return ids[0]
            }.value
            let sidebar = fixture.makeSidebarViewModel()
            defer { sidebar.setAppDatabase(nil) }
            let model = MainSearchModel(settings: testSettings)
            model.present(using: sidebar)
            #expect(await pollUntil { !model.isLoadingChats && model.chats.count == 25 })
            // A turn in a Thread of the next page moves it to the top and shifts every offset by one.
            try await Task.detached { try ChatThreadStore(dbQueue: queue).updateThread(id: oldest, title: "Moved") }.value
            model.loadMoreChats(using: sidebar)
            #expect(await pollUntil { !model.isLoadingChats && !model.hasMoreChats })
            #expect(model.chats.count == 26)
            #expect(Set(model.chats.map(\.id)).count == 26)
        }

        @Test(.timeLimit(.minutes(1)))
        func presentsSixRecentMeetingsAndProjectsInNewestOrder() async throws {
            let fixture = try MainSearchModelFixture()
            defer { fixture.stop() }
            try await fixture.insertProjectsAndMeetings(count: 8)
            let sidebar = fixture.makeSidebarViewModel()
            defer { sidebar.setAppDatabase(nil) }
            #expect(await pollUntil { sidebar.isProjectCatalogLoaded })

            let model = MainSearchModel(settings: testSettings)
            model.present(using: sidebar)
            #expect(await pollUntil { !model.isLoading && !model.isProjectCatalogLoading })

            #expect(model.isRecent)
            #expect(model.meetings.count == MainSearchDesign.recentResultLimit)
            #expect(model.projects.count == MainSearchDesign.recentResultLimit)
            #expect(model.meetings.map(\.meetingName) == (2 ... 7).reversed().map { "Meeting \($0)" })
            #expect(model.projects.map(\.projectDisplayName) == (2 ... 7).reversed().map { "Project \($0)" })
            #expect(model.selectedResultID == nil)

            model.moveSelection(by: 1)
            #expect(model.selectedResultID == model.resultIDs.first)
        }

        @Test(.timeLimit(.minutes(1)))
        func searchesFullTextAcrossPresentations() async throws {
            let fixture = try MainSearchModelFixture()
            defer { fixture.stop() }
            try await fixture.insertSearchContent()
            let sidebar = fixture.makeSidebarViewModel()
            defer { sidebar.setAppDatabase(nil) }
            #expect(await pollUntil { sidebar.isProjectCatalogLoaded })

            let model = MainSearchModel(settings: testSettings)

            model.present(using: sidebar)
            model.inputText = "Needle"
            model.queryDidChange(using: sidebar)
            #expect(await pollUntil { !model.isLoading && !model.isProjectCatalogLoading })
            #expect(model.meetings.map(\.meetingName) == ["Needle meeting"])
            #expect(model.projects.map(\.projectDisplayName) == ["Needle project"])

            model.dismiss()
            model.present(using: sidebar)
            model.inputText = "Needle"
            model.queryDidChange(using: sidebar)
            #expect(await pollUntil { !model.isLoading })
            #expect(model.meetings.map(\.meetingName) == ["Needle meeting"])
        }

        @Test(.timeLimit(.minutes(1)))
        func fullTextSearchDoesNotFallBackToSubstringMatching() async throws {
            let fixture = try MainSearchModelFixture()
            defer { fixture.stop() }
            try await fixture.insertSearchContent()
            let sidebar = fixture.makeSidebarViewModel()
            defer { sidebar.setAppDatabase(nil) }
            #expect(await pollUntil { sidebar.isProjectCatalogLoaded })

            let model = MainSearchModel(settings: testSettings)
            model.present(using: sidebar)
            model.inputText = "Needle"
            model.queryDidChange(using: sidebar)
            #expect(await pollUntil { !model.isLoading && !model.isProjectCatalogLoading })
            #expect(model.meetings.map(\.meetingName) == ["Needle meeting"])

            model.inputText = "eedle"
            model.queryDidChange(using: sidebar)
            #expect(model.meetings.isEmpty)
            #expect(await pollUntil { !model.isLoading && !model.isProjectCatalogLoading })
            #expect(model.meetings.isEmpty)
        }

        @Test(.timeLimit(.minutes(1)))
        func searchesMeetingsAndProjectsTogetherAndRejectsStaleQuery() async throws {
            let fixture = try MainSearchModelFixture()
            defer { fixture.stop() }
            try await fixture.insertSearchContent()
            let sidebar = fixture.makeSidebarViewModel()
            defer { sidebar.setAppDatabase(nil) }
            #expect(await pollUntil { sidebar.isProjectCatalogLoaded })

            let model = MainSearchModel(settings: testSettings)
            model.present(using: sidebar)
            model.inputText = "Older"
            model.queryDidChange(using: sidebar)
            model.inputText = "Needle"
            model.queryDidChange(using: sidebar)
            #expect(await pollUntil { !model.isLoading && !model.isProjectCatalogLoading && !model.isRecent })

            #expect(model.meetings.map(\.meetingName) == ["Needle meeting"])
            #expect(model.projects.map(\.projectDisplayName) == ["Needle project"])
        }

        @Test(.timeLimit(.minutes(1)))
        func presentsScreenshotMatchesAsTheirOwnResults() async throws {
            let fixture = try MainSearchModelFixture()
            defer { fixture.stop() }
            let expected = try await fixture.insertIndexedScreenshot(text: "Screenshot-only design token")
            let sidebar = fixture.makeSidebarViewModel()
            defer { sidebar.setAppDatabase(nil) }
            #expect(await pollUntil { sidebar.isProjectCatalogLoaded })

            let model = MainSearchModel(settings: testSettings)
            model.present(using: sidebar)
            model.inputText = "design token"
            model.queryDidChange(using: sidebar)
            #expect(model.presentedScreenshots.isEmpty)
            #expect(await pollUntil { !model.isLoading && !model.isLoadingScreenshots })

            #expect(model.meetings.isEmpty)
            #expect(model.screenshots.map(\.id) == [expected.screenshotID])
            #expect(model.presentedScreenshots.map(\.id) == [expected.screenshotID])
            #expect(model.screenshots.first?.meetingID == expected.meetingID)
            #expect(model.resultIDs == [.screenshot(expected.screenshotID)])
        }

        @Test(.timeLimit(.minutes(1)))
        func boundsProjectSearchResults() async throws {
            let fixture = try MainSearchModelFixture()
            defer { fixture.stop() }
            try await fixture.insertMatchingProjects(count: MainSearchDesign.projectResultLimit + 1)
            let sidebar = fixture.makeSidebarViewModel()
            defer { sidebar.setAppDatabase(nil) }
            #expect(await pollUntil { sidebar.isProjectCatalogLoaded })

            let model = MainSearchModel(settings: testSettings)
            model.present(using: sidebar)
            model.inputText = "Planning"
            model.queryDidChange(using: sidebar)
            #expect(await pollUntil { !model.isLoading && !model.isProjectCatalogLoading })

            #expect(model.projects.count == MainSearchDesign.projectResultLimit)
        }

        @Test(.timeLimit(.minutes(1)))
        func resolvesProjectQualifierIntoTokenAndFiltersMeetings() async throws {
            let fixture = try MainSearchModelFixture()
            defer { fixture.stop() }
            try await fixture.insertSearchContent()
            let sidebar = fixture.makeSidebarViewModel()
            defer { sidebar.setAppDatabase(nil) }
            #expect(await pollUntil {
                sidebar.areSearchProjectsLoaded && sidebar.isProjectCatalogLoaded
            })

            let model = MainSearchModel(settings: testSettings)
            model.present(using: sidebar)
            model.inputText = #"project:"Needle project""#
            #expect(model.submit(using: sidebar))
            #expect(await pollUntil { !model.isLoading && !model.isProjectCatalogLoading })

            #expect(model.tokens.count == 1)
            #expect(model.meetings.map(\.meetingName) == ["Needle meeting"])
            #expect(model.projects.isEmpty)
        }

        @Test(.timeLimit(.minutes(1)))
        func pagesMeetingSearchInFiftyItemBatches() async throws {
            let fixture = try MainSearchModelFixture()
            defer { fixture.stop() }
            try await fixture.insertMatchingMeetings(count: 51)
            let sidebar = fixture.makeSidebarViewModel()
            defer { sidebar.setAppDatabase(nil) }

            let model = MainSearchModel(settings: testSettings)
            model.present(using: sidebar)
            model.inputText = "Planning"
            model.queryDidChange(using: sidebar)
            #expect(await pollUntil { !model.isLoading && !model.isRecent })
            #expect(model.meetings.count == MainSearchDesign.meetingPageSize)
            #expect(model.hasMoreMeetings)

            model.loadMore(using: sidebar)
            #expect(await pollUntil { !model.isLoading && model.meetings.count == 51 })
            #expect(!model.hasMoreMeetings)
        }

        @Test(.timeLimit(.minutes(1)))
        func rankingChangeRestartsMeetingPagination() async throws {
            let originalPolicy = testSettings.meetingSearchRankingPolicy
            defer { testSettings.meetingSearchRankingPolicy = originalPolicy }
            testSettings.meetingSearchRankingPolicy = .standard
            let fixture = try MainSearchModelFixture()
            defer { fixture.stop() }
            try await fixture.insertMatchingMeetings(count: MainSearchDesign.meetingPageSize + 1)
            let sidebar = fixture.makeSidebarViewModel()
            defer { sidebar.setAppDatabase(nil) }

            let model = MainSearchModel(settings: testSettings)
            model.present(using: sidebar)
            model.inputText = "Planning"
            model.queryDidChange(using: sidebar)
            #expect(await pollUntil { !model.isLoading && model.meetings.count == MainSearchDesign.meetingPageSize })

            testSettings.meetingSearchRankingPolicy = .standard.settingWeight(3, for: .summary)
            model.loadMore(using: sidebar)

            #expect(await pollUntil { !model.isLoading })
            #expect(model.meetings.count == MainSearchDesign.meetingPageSize)
            #expect(model.hasMoreMeetings)
        }

        @Test(.timeLimit(.minutes(1)))
        func reportsLoadMoreFailureWithoutDiscardingTheFirstPage() async throws {
            let fixture = try MainSearchModelFixture()
            defer { fixture.stop() }
            try await fixture.insertMatchingMeetings(count: 51)
            let sidebar = fixture.makeSidebarViewModel()
            defer { sidebar.setAppDatabase(nil) }
            let model = MainSearchModel(settings: testSettings)
            model.present(using: sidebar)
            model.inputText = "Planning"
            model.queryDidChange(using: sidebar)
            #expect(await pollUntil { !model.isLoading && model.meetings.count == MainSearchDesign.meetingPageSize })
            try await fixture.manager.dbQueue.write { db in
                try db.execute(sql: "UPDATE search_index_state SET phase = 'failed' WHERE indexKind = 'fts'")
            }

            model.loadMore(using: sidebar)

            #expect(await pollUntil { !model.isLoading && model.errorMessage != nil })
            #expect(model.meetings.count == MainSearchDesign.meetingPageSize)
        }

        @Test(.timeLimit(.minutes(1)))
        func presentsEmptyStateAndReportsMissingWorkspace() async throws {
            let fixture = try MainSearchModelFixture()
            defer { fixture.stop() }
            let sidebar = fixture.makeSidebarViewModel()
            defer { sidebar.setAppDatabase(nil) }

            let model = MainSearchModel(settings: testSettings)
            model.present(using: sidebar)
            #expect(await pollUntil { !model.isLoading })
            #expect(!model.hasResults)
            #expect(model.errorMessage == nil)

            sidebar.setAppDatabase(nil)
            model.resetForWorkspaceChange(using: sidebar)

            #expect(model.errorMessage == L10n.searchRequiresWorkspace)
            #expect(!model.hasResults)
        }

        @Test(.timeLimit(.minutes(1)))
        func workspaceChangeAndDismissResetAllSearchState() async throws {
            let fixture = try MainSearchModelFixture()
            defer { fixture.stop() }
            try await fixture.insertSearchContent()
            let sidebar = fixture.makeSidebarViewModel()
            defer { sidebar.setAppDatabase(nil) }
            #expect(await pollUntil { sidebar.areSearchProjectsLoaded })

            let model = MainSearchModel(settings: testSettings)
            model.present(using: sidebar)
            model.inputText = #"project:"Needle project""#
            #expect(model.submit(using: sidebar))
            #expect(await pollUntil { !model.isLoading })
            #expect(!model.tokens.isEmpty)

            sidebar.setAppDatabase(nil)
            model.resetForWorkspaceChange(using: sidebar)
            #expect(model.inputText.isEmpty)
            #expect(model.tokens.isEmpty)
            #expect(!model.hasResults)

            model.dismiss()
            #expect(!model.isPresented)
            #expect(model.errorMessage == nil)
        }

        @Test(.timeLimit(.minutes(1)))
        func submittingPlainTextPreservesKeyboardSelection() async throws {
            let fixture = try MainSearchModelFixture()
            defer { fixture.stop() }
            try await fixture.insertMatchingMeetings(count: 2)
            let sidebar = fixture.makeSidebarViewModel()
            defer { sidebar.setAppDatabase(nil) }

            let model = MainSearchModel(settings: testSettings)
            model.present(using: sidebar)
            model.inputText = "Planning"
            model.queryDidChange(using: sidebar)
            #expect(await pollUntil { !model.isLoading && model.meetings.count == 2 })
            model.moveSelection(by: 1)
            let selection = model.selectedResultID

            #expect(!model.submit(using: sidebar))
            #expect(model.selectedResultID == selection)
            #expect(!model.isLoading)
        }

        @Test(.timeLimit(.minutes(1)))
        func clearsSelectionWhileReplacementSearchIsPending() async throws {
            let fixture = try MainSearchModelFixture()
            defer { fixture.stop() }
            try await fixture.insertMatchingMeetings(count: 2)
            let sidebar = fixture.makeSidebarViewModel()
            defer { sidebar.setAppDatabase(nil) }

            let model = MainSearchModel(settings: testSettings)
            model.present(using: sidebar)
            model.inputText = "Planning"
            model.queryDidChange(using: sidebar)
            #expect(await pollUntil { !model.isLoading && model.meetings.count == 2 })
            model.moveSelection(by: 1)
            #expect(model.selectedResultID != nil)

            model.inputText = "Missing"
            model.queryDidChange(using: sidebar)

            #expect(model.meetings.isEmpty)
            #expect(model.projects.isEmpty)
            #expect(model.selectedResultID == nil)
            model.dismiss()
        }

        @Test(.timeLimit(.minutes(1)))
        func preservesProjectSelectionWhenMeetingSearchFinishes() async throws {
            let fixture = try MainSearchModelFixture()
            defer { fixture.stop() }
            try await fixture.insertMatchingProjects(count: 3)
            try await fixture.insertMatchingMeetings(count: MainSearchDesign.meetingPageSize + 1)
            let sidebar = fixture.makeSidebarViewModel()
            defer { sidebar.setAppDatabase(nil) }
            #expect(await pollUntil { sidebar.isProjectCatalogLoaded })

            let model = MainSearchModel(settings: testSettings)
            model.present(using: sidebar)
            model.inputText = "Planning"
            model.queryDidChange(using: sidebar)
            #expect(await pollUntil {
                !model.isLoading && !model.isProjectCatalogLoading && model.projects.count == 3
            })
            #expect(model.hasMoreMeetings)

            model.moveSelection(by: -1)
            let selection = model.selectedResultID
            #expect(selection == model.projects.last.map { .project($0.id) })

            model.loadMore(using: sidebar)
            #expect(await pollUntil {
                !model.isLoading && model.meetings.count == MainSearchDesign.meetingPageSize + 1
            })
            #expect(model.selectedResultID == selection)
        }

        @Test(.timeLimit(.minutes(1)))
        func clearsProjectSelectionWhileCatalogResultsRebuild() async throws {
            let fixture = try MainSearchModelFixture()
            defer { fixture.stop() }
            try await fixture.insertMatchingProjects(count: 2)
            let sidebar = fixture.makeSidebarViewModel()
            defer { sidebar.setAppDatabase(nil) }
            #expect(await pollUntil { sidebar.isProjectCatalogLoaded })

            let model = MainSearchModel(settings: testSettings)
            model.present(using: sidebar)
            model.inputText = "Planning"
            model.queryDidChange(using: sidebar)
            #expect(await pollUntil { !model.isLoading && !model.isProjectCatalogLoading })
            model.moveSelection(by: 1)
            #expect(model.selectedResultID != nil)

            model.catalogDidChange(using: sidebar)

            #expect(model.projects.isEmpty)
            #expect(model.selectedResultID == nil)
            model.dismiss()
        }

        @Test(.timeLimit(.minutes(1)))
        func updatesProjectResultsWhenCatalogFinishesLoading() async throws {
            let fixture = try MainSearchModelFixture()
            defer { fixture.stop() }
            try await fixture.insertSearchContent()
            let sidebar = fixture.makeSidebarViewModel()
            defer { sidebar.setAppDatabase(nil) }

            let model = MainSearchModel(settings: testSettings)
            model.present(using: sidebar)
            #expect(model.isProjectCatalogLoading)
            #expect(model.projects.isEmpty)

            #expect(await pollUntil { sidebar.isProjectCatalogLoaded && !sidebar.allProjectItems.isEmpty })
            model.catalogDidChange(using: sidebar)
            #expect(await pollUntil { !model.isProjectCatalogLoading })

            #expect(!model.isProjectCatalogLoading)
            #expect(model.projects.map(\.projectDisplayName) == ["Needle project"])
        }

        @Test(.timeLimit(.minutes(1)))
        func resolvesPendingProjectQualifierAfterCatalogLoads() async throws {
            let fixture = try MainSearchModelFixture()
            defer { fixture.stop() }
            try await fixture.insertSearchContent()
            let sidebar = fixture.makeSidebarViewModel()
            defer { sidebar.setAppDatabase(nil) }

            let model = MainSearchModel(settings: testSettings)
            model.present(using: sidebar)
            model.inputText = #"project:"Needle project""#

            #expect(model.submit(using: sidebar))
            #expect(model.tokens.isEmpty)

            #expect(await pollUntil { sidebar.areSearchProjectsLoaded && !sidebar.flatProjects.isEmpty })
            model.catalogDidChange(using: sidebar)

            #expect(model.inputText.isEmpty)
            #expect(model.tokens.count == 1)
        }

        @Test(.timeLimit(.minutes(1)))
        func rebuildsMeetingSearchWhenClosedQualifierCatalogLoadsWithoutSubmit() async throws {
            let fixture = try MainSearchModelFixture()
            defer { fixture.stop() }
            try await fixture.insertSearchContent()
            let sidebar = fixture.makeSidebarViewModel()
            defer { sidebar.setAppDatabase(nil) }
            #expect(!sidebar.areSearchProjectsLoaded)

            let model = MainSearchModel(settings: testSettings)
            model.present(using: sidebar)
            model.inputText = #"project:"Needle project""#
            model.queryDidChange(using: sidebar)

            #expect(await pollUntil { sidebar.areSearchProjectsLoaded && sidebar.isProjectCatalogLoaded && !sidebar.flatProjects.isEmpty })
            model.catalogDidChange(using: sidebar)
            #expect(await pollUntil { !model.isLoading && !model.isProjectCatalogLoading })

            #expect(model.meetings.map(\.meetingName) == ["Needle meeting"])
            #expect(model.tokens.isEmpty)
        }
    }

    @MainActor
    private final class MainSearchModelFixture {
        let manager: AppDatabaseManager
        let searchIndexer: BackgroundJobWorker
        let workspace: WorkspaceRecord

        init() throws {
            manager = try AppDatabaseManager(path: ":memory:")
            searchIndexer = BackgroundJobWorker(
                dbQueue: manager.dataStore,
                screenshotAnalyzer: ScreenshotAnalysisService(runtime: TestPiRuntime { _ in TestPiTransport() }.service)
            )
            let workspaceURL = URL.temporaryDirectory
                .appending(path: "dahlia-main-search-\(UUID.v7())", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: workspaceURL, withIntermediateDirectories: true)
            workspace = WorkspaceRecord(
                id: .v7(),
                path: workspaceURL.path,
                name: "Search Test",
                createdAt: .now,
                lastOpenedAt: .now
            )
            try manager.dbQueue.write { db in try workspace.insert(db) }
        }

        func makeSidebarViewModel() -> SidebarViewModel {
            let settings = AppSettings()
            settings.currentWorkspace = workspace
            let sidebar = SidebarViewModel(settings: settings)
            sidebar.setAppDatabase(manager)
            return sidebar
        }

        func insertProjectsAndMeetings(count: Int) async throws {
            let start = Date(timeIntervalSince1970: 1_800_000_000)
            let workspaceID = workspace.id
            try await manager.dbQueue.write { db in
                for index in 0 ..< count {
                    try ProjectRecord(
                        id: .v7(),
                        workspaceId: workspaceID,
                        parentProjectId: nil,
                        name: "Project \(index)",
                        createdAt: start.addingTimeInterval(TimeInterval(index)),
                        projectType: .undefined
                    ).insert(db)
                    try Self.insertMeeting(
                        workspaceID: workspaceID,
                        name: "Meeting \(index)",
                        createdAt: start.addingTimeInterval(TimeInterval(index)),
                        in: db
                    )
                }
            }
            await searchIndexer.drain()
        }

        func insertSearchContent() async throws {
            let projectID = UUID.v7()
            let workspaceID = workspace.id
            try await manager.dbQueue.write { db in
                try ProjectRecord(
                    id: projectID,
                    workspaceId: workspaceID,
                    parentProjectId: nil,
                    name: "Needle project",
                    createdAt: .now,
                    projectType: .undefined
                ).insert(db)
                try Self.insertMeeting(workspaceID: workspaceID, name: "Needle meeting", projectID: projectID, in: db)
                try Self.insertMeeting(workspaceID: workspaceID, name: "Older meeting", in: db)
            }
            await searchIndexer.drain()
        }

        func insertIndexedScreenshot(text: String) async throws -> (screenshotID: UUID, meetingID: UUID) {
            let meetingID = UUID.v7()
            let screenshotID = UUID.v7()
            let workspaceID = workspace.id
            try await manager.dbQueue.write { db in
                try MeetingRecord(
                    id: meetingID,
                    workspaceId: workspaceID,
                    projectId: nil,
                    name: "Visual meeting",
                    createdAt: .now,
                    updatedAt: .now
                ).insert(db)
                try MeetingScreenshotRecord(
                    id: screenshotID,
                    meetingId: meetingID,
                    sessionId: nil,
                    capturedAt: .now,
                    imageData: Data([1]),
                    mimeType: "image/png",
                    ocrText: text,
                    caption: "Visual description"
                ).insertLegacyForTesting(db)
                try upsertDocument(
                    SearchDocumentProjection(
                        kind: "screenshot",
                        sourceID: screenshotID,
                        workspaceID: workspaceID,
                        meetingID: meetingID,
                        projectID: nil,
                        fields: SearchDocumentFields(
                            title: "",
                            description: "",
                            calendar: "",
                            tags: "",
                            projectPath: "",
                            ocr: text,
                            caption: "Visual description"
                        )
                    ),
                    generation: 1,
                    in: db
                )
                try db.execute(sql: "DELETE FROM jobs_background")
                try db.execute(sql: "UPDATE search_index_state SET phase = 'ready' WHERE indexKind = 'fts'")
            }
            return (screenshotID, meetingID)
        }

        func insertMatchingMeetings(count: Int) async throws {
            let workspaceID = workspace.id
            try await manager.dbQueue.write { db in
                for index in 0 ..< count {
                    try Self.insertMeeting(workspaceID: workspaceID, name: "Planning \(index)", in: db)
                }
            }
            await searchIndexer.drain()
        }

        func insertMatchingProjects(count: Int) async throws {
            let workspaceID = workspace.id
            try await manager.dbQueue.write { db in
                for index in 0 ..< count {
                    try ProjectRecord(
                        id: .v7(),
                        workspaceId: workspaceID,
                        parentProjectId: nil,
                        name: "Planning \(index)",
                        createdAt: .now,
                        projectType: .undefined
                    ).insert(db)
                }
            }
            await searchIndexer.drain()
        }

        func stop() {
            if let url = workspace.url {
                try? FileManager.default.removeItem(at: url)
            }
        }

        private nonisolated static func insertMeeting(
            workspaceID: UUID,
            name: String,
            projectID: UUID? = nil,
            createdAt: Date = .now,
            in db: Database
        ) throws {
            try MeetingRecord(
                id: .v7(),
                workspaceId: workspaceID,
                projectId: projectID,
                name: name,
                createdAt: createdAt,
                updatedAt: createdAt
            ).insert(db)
        }
    }

#endif
