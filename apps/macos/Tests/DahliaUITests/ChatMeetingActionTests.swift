import DahliaFoundation
import DahliaStorage
@testable import DahliaDomain
@testable import DahliaUI
#if canImport(Testing)
    import DahliaAI
    import Foundation
    import GRDB
    import Testing

    @MainActor
    struct ChatMeetingActionTests {
        @Test(arguments: [false, true])
        func mountingChatLoadsModelsAndPreservesContextFailure(failsBeforeMount: Bool) async throws {
            let service = TestChatService(mode: .complete, delaysModels: true)
            let database = try AppDatabaseManager(path: ":memory:")
            let origin = workspace("Unavailable")
            let settings = TestChatFixtures.appSettings()
            settings.currentWorkspace = origin
            let coordinator = ChatCoordinator(service: service, settings: settings)
            coordinator.sendInNewDockedChat("Create Canvas", meetingTarget: ChatMeetingTarget(
                workspaceID: origin.id, meetingID: .v7(), dbQueue: database.dataStore
            ))
            let session = coordinator.dockedSession
            if !failsBeforeMount { #expect(session.turnControl.isGenerating) }
            try #require(await pollUntil { await service.modelsWaitingCount == 1 })
            let backgroundListings = await service.modelListings
            if failsBeforeMount {
                try #require(await pollUntil { !session.hasPendingGenerationWork })
            }
            let attachment = Task {
                await coordinator.restoreSession(session)
            }
            try #require(await pollUntil {
                let listings = await service.modelListings
                let waiting = await service.modelsWaitingCount
                return listings == backgroundListings + 1 && waiting == 2
            })
            try #require(await pollUntil { !session.hasPendingGenerationWork })
            await service.resumeDelayedModels()
            await attachment.value
            #expect(!session.composer.models.isEmpty)
            #expect(session.errorMessage == L10n.chatSelectedMeetingUnavailable)
            #expect(session.hasRetryableSubmission)
            #expect(await service.sentTextBlocks.isEmpty)
            #expect(try await !(service.models(forceRefresh: false)).isEmpty)
        }

        @Test
        func attachingPreservedWindowBeforeFirstAcceptanceKeepsLiveMessages() async throws {
            let service = TestChatService(mode: .delayTurnHandleIgnoringCancellation, delaysLoad: true, returnsEmptyHistory: true)
            let settings = TestChatFixtures.appSettings()
            settings.currentWorkspace = workspace("Live window")
            let coordinator = ChatCoordinator(service: service, settings: settings)
            let previous = coordinator.dockedSession
            previous.composer.draft = "Keep streaming"
            previous.sendDraft()
            try #require(await pollUntil { await service.isSendWaiting })
            #expect(previous.backendThreadID != nil)
            #expect(previous.timeline.messages.isEmpty)
            coordinator.sendInNewDockedChat("Create Canvas")
            #expect(coordinator.detachedSessionIDs.isEmpty)
            coordinator.dockedSession.stop()

            var finishedAttaching = false
            let attachment = Task {
                await coordinator.restoreSession(previous)
                finishedAttaching = true
            }
            try #require(await pollUntil {
                if finishedAttaching { return true }
                return await service.isLoadWaiting
            })
            await service.resumeDelayedSend()
            try #require(await pollUntil { previous.turnControl.activeTurnID != nil })
            // Force an already-started history restore to finish after live rows have been published.
            if await service.isLoadWaiting { await service.resumeDelayedLoad() }
            await attachment.value
            await service.yieldBlockedEvent(.delta(itemID: "item-1", text: "Still streaming"))
            #expect(await pollUntil { previous.timeline.messages.contains { $0.role == .assistant && $0.text.contains("Still streaming") } })
            #expect(previous.timeline.messages.filter { $0.role == .user }.map(\.text) == ["Keep streaming"])
            #expect(await service.resumedThreadIDs.isEmpty)
            previous.stop()
            try #require(await pollUntil { !previous.hasPendingGenerationWork })
            coordinator.detachedWindowClosed(sessionID: previous.id)
        }

        @Test(arguments: ["text", "image", "meeting", "thread", "preparingImage", "queued"])
        func freshActionKeepsUnsentWorkWithoutOpeningAWindow(content: String) async throws {
            let service = TestChatService(mode: .complete)
            let settings = TestChatFixtures.appSettings()
            settings.currentWorkspace = workspace("Draft")
            let coordinator = ChatCoordinator(service: service, settings: settings)
            let previous = coordinator.dockedSession
            let image = ChatImageAttachment(data: Data([1]), mimeType: "image/png")
            switch content {
            case "text": previous.composer.draft = "Unsent work"
            case "image": previous.composer.attachedImages = [image]
            case "meeting": previous.composer.selectedMeetingReferenceIDs = [.v7()]
            case "thread":
                previous.composer.selectedThreadReferences = [ChatThreadSummary(id: "reference", title: "Reference", updatedAt: .now)]
            case "preparingImage": previous.composer.pendingImagePreparationCount = 1
            default:
                previous.turnControl.isQueuePaused = true
                previous.turnControl.pendingManualInputs = [ChatManualSubmission(text: "Queued work", images: [])]
            }
            #expect(previous.backendThreadID == nil)

            coordinator.sendInNewDockedChat("Create Canvas")

            #expect(coordinator.detachedSessionIDs.isEmpty)
            #expect(coordinator.unstartedSessions.contains { $0.id == previous.id })
            #expect(coordinator.session(for: previous.id) === previous)
            #expect(coordinator.dockedSessionID != previous.id)
            #expect(!previous.turnControl.isReleased)
            #expect(previous.composer.hasComposerContent || previous.composer.pendingImagePreparationCount > 0 || !previous.turnControl
                .pendingManualInputs.isEmpty)
            if content == "text" { #expect(previous.composer.draft == "Unsent work") }
            if content == "image" { #expect(previous.composer.attachedImages == [image]) }
            try #require(await pollUntil { !coordinator.dockedSession.hasPendingGenerationWork })

            coordinator.showLiveSession(previous.id)
            #expect(coordinator.dockedSession === previous)
            previous.composer.draft = ""
            previous.composer.attachedImages = []
            previous.composer.selectedMeetingReferenceIDs = []
            previous.composer.selectedThreadReferences = []
            previous.composer.pendingImagePreparationCount = 0
            previous.turnControl.pendingManualInputs.removeAll()
            coordinator.newDockedChat()
            #expect(coordinator.session(for: previous.id) == nil)
            #expect(previous.turnControl.isReleased)
        }

        @Test(arguments: [false, true])
        func fullScreenDraftHistoryRestoresEachComposerAndPanelPreference(panelVisible: Bool) async {
            let coordinator = ChatCoordinator(service: TestChatService(mode: .complete), settings: TestChatFixtures.appSettings())
            let navigation = MainWindowNavigation(openMainWindow: {})
            let first = coordinator.dockedSession
            first.composer.draft = "First draft"
            let firstLocation = coordinator.dockedLocation
            navigation.recordNavigation(to: firstLocation)
            coordinator.newDockedChat(showDockedSidebar: false)
            let second = coordinator.dockedSession
            second.composer.draft = "Second draft"
            let secondLocation = coordinator.dockedLocation
            navigation.recordNavigation(to: secondLocation)
            #expect(firstLocation != secondLocation)
            await coordinator.openHistoryThread(ChatThreadSummary(id: "saved", title: "Saved", updatedAt: .now), showDockedSidebar: false)
            navigation.recordNavigation(to: coordinator.dockedLocation)
            coordinator.isDockedVisible = panelVisible
            let restore: (MainWindowLocation) -> Void = { location in
                if case let .chatDraft(_, id) = location { coordinator.showLiveSession(id, showDockedSidebar: false) }
            }
            let validate: (MainWindowLocation) async -> Bool = { location in
                if case let .chatDraft(account, id) = location { return coordinator.session(for: id)?.accountID == account }
                return true
            }
            await navigation.goBack(validatingWith: validate, restoringWith: restore)
            #expect(coordinator.dockedSession === second && coordinator.dockedSession.composer.draft == "Second draft")
            await navigation.goBack(validatingWith: validate, restoringWith: restore)
            #expect(coordinator.dockedSession === first && coordinator.dockedSession.composer.draft == "First draft")
            await navigation.goForward(validatingWith: validate, restoringWith: restore)
            #expect(coordinator.dockedSession === second)
            coordinator.showLiveSession(second.id, showDockedSidebar: false)
            #expect(coordinator.isDockedVisible == panelVisible)
            second.composer.draft = ""
            coordinator.newDockedChat(showDockedSidebar: false)
            #expect(coordinator.session(for: second.id) == nil)
            navigation.recordNavigation(to: .projects)
            await navigation.goBack(validatingWith: validate, restoringWith: restore)
            #expect(coordinator.dockedSession === first)
        }

        @Test(arguments: [false, true])
        func targetedRetryKeepsOriginalMeetingAfterSelectionChanges(failsDuringOutput: Bool) async throws {
            let database = try AppDatabaseManager(path: ":memory:")
            let origin = workspace("Origin")
            let other = workspace("Other")
            let meetingID = UUID.v7()
            try await insertMeeting(id: meetingID, workspace: origin, database: database)
            let service = TestChatService(mode: failsDuringOutput ? .complete : .failThenComplete)
            if failsDuringOutput { await service.failNextTurn(with: .invalidProtocolResponse) }
            let settings = TestChatFixtures.appSettings()
            settings.currentWorkspace = origin
            let coordinator = ChatCoordinator(service: service, settings: settings)
            let target = ChatMeetingTarget(workspaceID: origin.id, meetingID: meetingID, dbQueue: database.dataStore)
            coordinator.sendInNewDockedChat("Create Canvas", meetingTarget: target)
            let session = coordinator.dockedSession
            try #require(await pollUntil { !session.hasPendingGenerationWork && session.errorMessage != nil })
            #expect(await service.sentTextBlocks.count == 1)

            let otherDatabase = try AppDatabaseManager(path: ":memory:")
            let otherMeetingID = UUID.v7()
            try await insertMeeting(id: otherMeetingID, workspace: other, database: otherDatabase)
            settings.currentWorkspace = other
            coordinator.updateCurrentContext(
                workspaceID: other.id, meetingID: otherMeetingID, draftMeeting: nil, dbQueue: otherDatabase.dbQueue
            )
            try await database.dbQueue.write { db in
                var meeting = try #require(try MeetingRecord.fetchOne(db, key: meetingID))
                meeting.name = "Updated origin"
                try meeting.update(db)
            }
            session.retry()
            try #require(await pollUntil { !session.hasPendingGenerationWork })

            let attempts = await service.sentTextBlocks
            #expect(attempts.count == 2)
            let retried = try ChatPromptCodec.decodeTextBlocks(#require(attempts.last))
            #expect(retried.context == .meeting(id: meetingID, name: "Updated origin", calendarEvent: nil))
            #expect(session.errorMessage == nil)
        }

        @Test(arguments: ["deleted", "crossWorkspace", "missingInitially"])
        func targetedRetryRejectsUnavailableMeeting(state: String) async throws {
            let database = try AppDatabaseManager(path: ":memory:")
            let origin = workspace("Origin")
            let other = workspace("Other")
            let meetingID = UUID.v7()
            if state != "missingInitially" { try await insertMeeting(id: meetingID, workspace: origin, database: database) }
            let service = TestChatService(mode: .failThenComplete)
            let settings = TestChatFixtures.appSettings()
            settings.currentWorkspace = origin
            let coordinator = ChatCoordinator(service: service, settings: settings)
            let target = ChatMeetingTarget(
                workspaceID: state == "crossWorkspace" ? other.id : origin.id,
                meetingID: meetingID, dbQueue: database.dataStore
            )
            coordinator.sendInNewDockedChat("Create Canvas", meetingTarget: target)
            let session = coordinator.dockedSession
            try #require(await pollUntil { !session.hasPendingGenerationWork && session.errorMessage != nil })
            let otherMeetingID = UUID.v7()
            try await insertMeeting(id: otherMeetingID, workspace: other, database: database)
            settings.currentWorkspace = other
            coordinator.updateCurrentContext(
                workspaceID: other.id, meetingID: otherMeetingID, draftMeeting: nil, dbQueue: database.dataStore
            )
            try await database.dbQueue.write { db in
                if state == "deleted" {
                    try MeetingRecord.deleteOne(db, key: meetingID)
                }
            }
            session.retry()
            try #require(await pollUntil { !session.hasPendingGenerationWork })
            #expect(session.errorMessage == L10n.chatSelectedMeetingUnavailable)
            #expect(await service.sentTextBlocks.count == (state == "deleted" ? 1 : 0))
        }

        private func workspace(_ name: String) -> WorkspaceRecord {
            WorkspaceRecord(id: .v7(), path: "/tmp/chat-meeting-action-\(name)", name: name, createdAt: .now, lastOpenedAt: .now)
        }

        private func insertMeeting(id: UUID, workspace: WorkspaceRecord, database: AppDatabaseManager) async throws {
            try await database.dbQueue.write { db in
                try workspace.insert(db)
                try MeetingRecord(
                    id: id, workspaceId: workspace.id, projectId: nil, name: "Origin meeting", status: .ready,
                    duration: nil, createdAt: .now, updatedAt: .now
                ).insert(db)
            }
        }
    }
#endif
