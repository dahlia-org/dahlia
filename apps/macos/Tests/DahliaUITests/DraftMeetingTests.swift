import DahliaAI
import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB
@testable import DahliaDomain
@testable import DahliaUI

#if canImport(Testing)
    import Testing

    @MainActor
    struct DraftMeetingTests {
        private let testSettingsFixture: SettingsCatalogFixture
        private var testSettings: AppSettings { testSettingsFixture.settings }

        init() throws { testSettingsFixture = try SettingsCatalogFixture() }

        @Test
        func emptyDraftDoesNotPersistMeetingRecord() throws {
            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                settings: testSettings,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: SummaryService.runner(runtime: TestPiRuntime { _ in TestPiTransport() }.service)
            )
            let database = try AppDatabaseManager(path: ":memory:")

            viewModel.details.beginDraftMeeting(
                dbQueue: database.dataStore,
                workspaceURL: URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            )

            let meetingCount = try database.dbQueue.read(MeetingRecord.fetchCount)

            #expect(viewModel.details.hasDraftMeeting)
            #expect(viewModel.details.draftMeetingTitle == L10n.newMeeting)
            #expect(meetingCount == 0)
        }

        @Test
        func noteMaterializesDraftBeforeNavigation() async throws {
            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                settings: testSettings,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: SummaryService.runner(runtime: TestPiRuntime { _ in TestPiTransport() }.service)
            )
            let database = try AppDatabaseManager(path: ":memory:")
            let workspaceURL = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            let workspace = WorkspaceRecord(
                id: .v7(),
                path: workspaceURL.path,
                name: "Test Workspace",
                createdAt: .now,
                lastOpenedAt: .now
            )
            try await database.dbQueue.write { db in
                try workspace.insert(db)
            }
            let previousWorkspace = testSettings.currentWorkspace
            testSettings.currentWorkspace = workspace
            defer { testSettings.currentWorkspace = previousWorkspace }

            viewModel.details.beginDraftMeeting(
                dbQueue: database.dataStore,
                workspaceURL: workspaceURL
            )
            let draftID = try #require(viewModel.details.draftMeeting?.id)
            viewModel.notes.text = "Keep this note"

            viewModel.details.clearCurrentMeeting()
            #expect(await viewModel.details.finishMeetingEdits() == nil)
            #expect(viewModel.details.currentMeetingId == nil)
            let materialization = try #require(viewModel.consumeDraftMaterializations().first)

            let persisted = try await database.dbQueue.read { db in
                try (
                    MeetingRecord.fetchCount(db),
                    MeetingNoteRecord.fetchOne(db)?.text,
                    MeetingRecord.fetchOne(db)?.id
                )
            }
            #expect(persisted.0 == 1)
            #expect(persisted.1 == "Keep this note")
            #expect(persisted.2 == materialization.meetingID)
            #expect(materialization.draftID == draftID)
        }

        @Test
        func consecutiveDraftMaterializationsAreDeliveredWithoutLoss() async throws {
            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                settings: testSettings,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: SummaryService.runner(runtime: TestPiRuntime { _ in TestPiTransport() }.service)
            )
            let database = try AppDatabaseManager(path: ":memory:")
            let workspaceURL = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            let workspace = WorkspaceRecord(
                id: .v7(),
                path: workspaceURL.path,
                name: "Test Workspace",
                createdAt: .now,
                lastOpenedAt: .now
            )
            try await database.dbQueue.write { db in
                try workspace.insert(db)
            }
            let previousWorkspace = testSettings.currentWorkspace
            testSettings.currentWorkspace = workspace
            defer { testSettings.currentWorkspace = previousWorkspace }

            viewModel.details.beginDraftMeeting(dbQueue: database.dataStore, workspaceURL: workspaceURL)
            let firstDraftID = try #require(viewModel.details.draftMeeting?.id)
            viewModel.notes.text = "Persist the first draft"

            viewModel.details.beginDraftMeeting(dbQueue: database.dataStore, workspaceURL: workspaceURL)
            let secondDraftID = try #require(viewModel.details.draftMeeting?.id)
            viewModel.notes.text = "Persist the second draft"
            viewModel.details.clearCurrentMeeting()
            #expect(await viewModel.details.finishMeetingEdits() == nil)
            #expect(viewModel.details.currentMeetingId == nil)

            let materializations = viewModel.consumeDraftMaterializations()
            #expect(materializations.map(\.draftID) == [firstDraftID, secondDraftID])
            #expect(Set(materializations.map(\.meetingID)).count == 2)
            #expect(try await database.dbQueue.read(MeetingRecord.fetchCount) == 2)
        }

        @Test
        func clearingANoteBeforeTheFirstSaveCompletesDoesNotRestoreItsOldText() async throws {
            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                settings: testSettings,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: SummaryService.runner(runtime: TestPiRuntime { _ in TestPiTransport() }.service)
            )
            let database = try AppDatabaseManager(path: ":memory:")
            let workspace = WorkspaceRecord(id: .v7(), path: nil, name: "Test", createdAt: .now, lastOpenedAt: .now)
            try await database.dbQueue.write { try workspace.insert($0) }
            let previousWorkspace = testSettings.currentWorkspace
            testSettings.currentWorkspace = workspace
            defer { testSettings.currentWorkspace = previousWorkspace }
            viewModel.details.beginDraftMeeting(dbQueue: database.dataStore, workspaceURL: nil)
            let draft = try #require(viewModel.details.draftMeeting)
            viewModel.notes.text = "Text erased before saving"
            viewModel.details.clearCurrentMeeting()
            viewModel.details.restoreDraftMeeting(draft, noteText: "", dbQueue: database.dataStore, workspaceURL: nil)
            viewModel.details.clearCurrentMeeting()
            #expect(await viewModel.details.finishMeetingEdits() == nil)
            #expect(viewModel.details.currentMeetingId == nil)
            #expect(try await database.dbQueue.read { try MeetingNoteRecord.fetchOne($0, key: draft.id)?.text.isEmpty } == true)
        }

        @Test
        func draftPreservesActiveRecordingContext() async throws {
            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                settings: testSettings,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: SummaryService.runner(runtime: TestPiRuntime { _ in TestPiTransport() }.service)
            )
            let database = try AppDatabaseManager(path: ":memory:")
            let workspaceURL = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            let workspaceID = UUID.v7()
            try await database.dbQueue.write { db in
                try WorkspaceRecord(
                    id: workspaceID,
                    path: workspaceURL.path,
                    name: "Test Workspace",
                    createdAt: .now,
                    lastOpenedAt: .now
                ).insert(db)
            }
            await viewModel.details.createEmptyMeeting(
                dbQueue: database.dataStore,
                projectURL: nil,
                workspaceId: workspaceID,
                projectId: nil,
                name: "Recording",
                workspaceURL: workspaceURL
            )
            let recordingMeetingID = try #require(viewModel.details.currentMeetingId)
            let recordingStore = viewModel.details.store

            viewModel.isListening = true
            viewModel.notes.text = "Unsaved recording note"

            viewModel.details.beginDraftMeeting(
                dbQueue: database.dataStore,
                workspaceURL: workspaceURL
            )

            #expect(await viewModel.details.finishMeetingEdits() == nil)
            #expect(viewModel.details.currentMeetingId == nil)
            let persistedNote = try await database.dbQueue.read { db in
                try MeetingNoteRecord.fetchOne(db, key: recordingMeetingID)
            }

            #expect(viewModel.details.hasDraftMeeting)
            #expect(viewModel.details.currentMeetingId == nil)
            #expect(viewModel.recordingMeetingId == recordingMeetingID)
            #expect(persistedNote?.text == "Unsaved recording note")

            viewModel.details.returnToRecordingMeeting()

            #expect(viewModel.details.currentMeetingId == recordingMeetingID)
            #expect(viewModel.details.store === recordingStore)
        }

        @Test
        func finalizationRejectsDraftWithoutClearingSelection() {
            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                settings: testSettings,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: SummaryService.runner(runtime: TestPiRuntime { _ in TestPiTransport() }.service)
            )
            let sidebarViewModel = SidebarViewModel()
            let selectedMeetingID = UUID.v7()
            sidebarViewModel.selectMeeting(selectedMeetingID)
            viewModel.isFinalizingRecording = true
            let coordinator = MeetingLaunchCoordinator(
                viewModel: viewModel,
                sidebarViewModel: sidebarViewModel,
                mainWindowNavigation: MainWindowNavigation(
                    openMainWindow: {},
                    openMainWindowWithoutActivation: {}
                ),
                onRecordingDidStart: {},
                onRecordingDidStop: {}
            )

            coordinator.createDraftMeeting()

            #expect(!viewModel.details.hasDraftMeeting)
            #expect(sidebarViewModel.selectedMeetingId == selectedMeetingID)
        }

        @Test
        func createsDraftInSelectedProject() throws {
            let database = try AppDatabaseManager(path: ":memory:")
            let workspaceURL = FileManager.default.temporaryDirectory
                .appending(path: "dahlia-project-draft-\(UUID.v7())", directoryHint: .isDirectory)
            let workspace = WorkspaceRecord(
                id: .v7(),
                path: workspaceURL.path,
                name: "Test",
                createdAt: .now,
                lastOpenedAt: .now
            )
            let settings = AppSettings()
            settings.currentWorkspace = workspace
            let sidebarViewModel = SidebarViewModel(settings: settings)
            sidebarViewModel.setAppDatabase(database)
            defer { sidebarViewModel.setAppDatabase(nil) }
            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                settings: testSettings,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: SummaryService.runner(runtime: TestPiRuntime { _ in TestPiTransport() }.service)
            )
            let navigation = MainWindowNavigation(
                openMainWindow: {},
                openMainWindowWithoutActivation: {}
            )
            let coordinator = MeetingLaunchCoordinator(
                viewModel: viewModel,
                sidebarViewModel: sidebarViewModel,
                mainWindowNavigation: navigation,
                onRecordingDidStart: {},
                onRecordingDidStop: {}
            )
            let project = ProjectOverviewItem(
                projectId: .v7(),
                projectName: "Parent/Project",
                createdAt: .now,
                meetingCount: 0
            )

            coordinator.createDraftMeeting(in: project)

            #expect(viewModel.details.draftMeeting?.projectId == project.projectId)
            #expect(viewModel.details.draftMeeting?.projectName == project.projectName)
            #expect(viewModel.details.draftMeeting?.projectURL == workspaceURL.appending(path: project.projectName, directoryHint: .isDirectory))
            guard case let .meetingDraft(navigationDraft, noteText) = navigation.currentLocation else {
                Issue.record("Expected meeting draft navigation")
                return
            }
            #expect(navigationDraft == viewModel.details.draftMeeting)
            #expect(noteText.isEmpty)
        }

        @Test
        func restoresCalendarDraftWithIdentityMetadataAndNote() throws {
            let database = try AppDatabaseManager(path: ":memory:")
            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                settings: testSettings,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: SummaryService.runner(runtime: TestPiRuntime { _ in TestPiTransport() }.service)
            )
            let workspaceURL = FileManager.default.temporaryDirectory
            let event = CalendarEvent(
                id: "calendar::event",
                calendarID: "calendar",
                calendarName: "Work",
                calendarColorHex: nil,
                platformId: "event",
                title: "Design review",
                description: "",
                icalUid: "event@example.com",
                startDate: Date(timeIntervalSince1970: 1_776_384_000),
                endDate: Date(timeIntervalSince1970: 1_776_387_600),
                isAllDay: false,
                conferenceURI: nil
            )
            let draft = DraftMeeting(
                id: .v7(),
                title: "Renamed review",
                linkedCalendarEvent: event,
                projectId: .v7(),
                projectName: "Customer"
            )

            viewModel.details.restoreDraftMeeting(
                draft,
                noteText: "Questions to ask",
                dbQueue: database.dataStore,
                workspaceURL: workspaceURL
            )

            #expect(viewModel.details.draftMeeting == draft)
            #expect(viewModel.notes.text == "Questions to ask")
            #expect(viewModel.details.currentProjectId == draft.projectId)
            #expect(viewModel.details.currentProjectName == draft.projectName)
            #expect(try database.dbQueue.read(MeetingRecord.fetchCount) == 0)
        }
    }
#endif
