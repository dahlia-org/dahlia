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
    struct ChatCoordinatorTests {
        @Test func restoringAndReusingLiveChatPreservesTheOtherDraft() {
            let coordinator = ChatCoordinator(service: CoordinatorTestChatService(), settings: AppSettings())
            let previous = coordinator.dockedSession
            previous.composer.draft = "unsent work"
            let live = coordinator.restoreLiveSession(threadID: "live-thread")
            #expect(coordinator.detachedSessionIDs.isEmpty)
            #expect(live.backendThreadID == "live-thread")
            #expect(coordinator.dockedSession === live)
            live.composer.draft = "live question"
            coordinator.showLiveSession(previous.id)
            #expect(coordinator.dockedSession === previous)
            #expect(previous.composer.draft == "unsent work")
            #expect(coordinator.session(for: live.id)?.composer.draft == "live question")
        }

        @Test func committedShelfChangesRefreshHistoryWithoutRuntimeChanges() async throws {
            let database = try AppDatabaseManager(path: ":memory:")
            let service = CoordinatorTestChatService()
            let coordinator = ChatCoordinator(service: service, settings: AppSettings())
            let thread = ChatThreadRecord(id: UUID.v7().uuidString, accountID: "local", title: "Worker", createdAt: .now, updatedAt: .now)
            let taskID = UUID.v7().uuidString
            let agentID = try await database.dbQueue.write { db in
                let agent = try AgentRecord.insertForTest(in: db)
                try thread.insert(db)
                try AgentTaskRecord(
                    id: taskID, agentID: agent.id, title: "Work", instructions: "", threadID: thread.id,
                    status: "active", createdAt: .now, updatedAt: .now
                ).insert(db)
                return agent.id
            }
            let observation = Task { await coordinator.observeSettledThreads(in: ChatThreadStore(dbQueue: database.dbQueue)) }
            defer { observation.cancel() }
            await waitUntil { await service.historyRequests == 1 }
            // Same service operation as task_finish, with no runtime state emission or panel callback.
            try await Task.detached {
                try AgentInboxService(dbQueue: database.dbQueue, agentID: agentID).finishTask(taskID: taskID, status: "done")
            }.value
            await waitUntil { await service.historyRequests == 2 }
            #expect(await service.historyRequests == 2)
            #expect(try await database.dbQueue.read { try ChatThreadRecord.fetchOne($0, key: thread.id)?.settledAt != nil })
        }

        @Test func activeThreadChangesPreserveBothLoadedShelves() async throws {
            let database = try AppDatabaseManager(path: ":memory:")
            let first = ChatThreadRecord(id: UUID.v7().uuidString, accountID: "local", title: "Existing", createdAt: .now, updatedAt: .now)
            var previous = ChatThreadRecord(id: UUID.v7().uuidString, accountID: "local", title: "Settled", createdAt: .now, updatedAt: .now)
            previous.settledAt = .now
            let previouslySettled = previous
            try await database.dbQueue.write { db in
                try first.insert(db)
                try previouslySettled.insert(db)
            }
            let service = CoordinatorTestChatService()
            await service.enablePagedHistory()
            let coordinator = ChatCoordinator(service: service, settings: AppSettings())
            let observation = Task { await coordinator.observeSettledThreads(in: ChatThreadStore(dbQueue: database.dbQueue)) }
            defer { observation.cancel() }
            await waitUntil { await service.historyRequests == 1 }
            await coordinator.loadMoreHistory()
            await coordinator.loadMoreSettled()
            let active = coordinator.history.map(\.id), settled = coordinator.settledHistory.map(\.id)
            #expect(active.count == 2 && settled.count == 2)
            let activeCursor = coordinator.historyCursor, settledCursor = coordinator.settledCursor
            let inserted = ChatThreadRecord(id: UUID.v7().uuidString, accountID: "local", title: "Unrelated", createdAt: .now, updatedAt: .now)
            try await database.dbQueue.write { try inserted.insert($0) }
            await waitUntil { await MainActor.run { coordinator.activeCount == 2 } }
            #expect(coordinator.history.map(\.id) == active && coordinator.settledHistory.map(\.id) == settled)
            #expect(coordinator.historyCursor == activeCursor && coordinator.settledCursor == settledCursor)
            try await database.dbQueue.write { _ = try ChatThreadRecord.deleteOne($0, key: inserted.id) }
            await waitUntil { await MainActor.run { coordinator.activeCount == 1 } }
            #expect(coordinator.history.map(\.id) == active && coordinator.settledHistory.map(\.id) == settled)
            #expect(await service.historyRequests == 2)
            // Membership changes even though one transaction leaves the same settled count.
            try await database.dbQueue.write { db in
                try db.execute(sql: "UPDATE chat_threads SET settledAt=? WHERE id=?", arguments: [Date(), first.id])
                try db.execute(sql: "UPDATE chat_threads SET settledAt=NULL WHERE id=?", arguments: [previouslySettled.id])
            }
            await waitUntil { await service.historyRequests == 3 }
            #expect(coordinator.history.map(\.id) == ["history-thread"])
        }

        @Test(arguments: [false, true])
        func busyFallbackPreservesHistoryReloadErrors(settledHistoryFails: Bool) async {
            let service = CoordinatorTestChatService(failFirstHistoryRequest: !settledHistoryFails)
            await service.failSettledHistory(settledHistoryFails)
            await service.rejectSettle(on: "b", busy: true)
            let coordinator = ChatCoordinator(service: service, settings: AppSettings())

            await coordinator.setSettled([Self.threadSummary(id: "b")], true)

            #expect(coordinator.historyError == PiRuntimeError.processExited(nil).localizedDescription)
            #expect(await service.historyRequests == 1)
            await service.failSettledHistory(false)
            await coordinator.refreshHistory()
            #expect(coordinator.historyError == nil)
            #expect(coordinator.history.map(\.id) == ["history-thread"])
        }

        @Test(arguments: [["b"], ["a", "b", "c"], []])
        func allBusySettlesReportTheRejectionAfterRefreshing(ids: [String]) async {
            let service = CoordinatorTestChatService()
            for id in ids {
                await service.rejectSettle(on: id, busy: true)
            }
            let coordinator = ChatCoordinator(service: service, settings: AppSettings())

            await coordinator.setSettled(ids.map { Self.threadSummary(id: $0) }, true)

            #expect(await service.settleAttempts == ids)
            #expect(await service.settledIDs.isEmpty)
            #expect(await service.historyRequests == 1)
            #expect(coordinator.historyError == (ids.isEmpty ? nil : L10n.chatCannotSettleActiveThread))
        }

        @Test(arguments: [false, true])
        func bulkSettlingSkipsBusyTargetsAndRefreshesOnce(settled: Bool) async {
            let service = CoordinatorTestChatService()
            await service.rejectSettle(on: "b", busy: true)
            let coordinator = ChatCoordinator(service: service, settings: AppSettings())
            let targets = ["a", "b", "c"].map { Self.threadSummary(id: $0) }

            await coordinator.setSettled(targets, settled)

            #expect(await service.settleAttempts == ["a", "b", "c"])
            #expect(await service.settledIDs == (settled ? ["a", "c"] : ["a", "b", "c"]))
            #expect(await service.historyRequests == 1)
            #expect(coordinator.historyError == nil)
        }

        @Test func bulkSettlingReportsRealWriteFailuresAfterRefreshing() async {
            let service = CoordinatorTestChatService()
            await service.rejectSettle(on: "b", busy: false)
            let coordinator = ChatCoordinator(service: service, settings: AppSettings())
            let targets = ["a", "b", "c"].map { Self.threadSummary(id: $0) }

            await coordinator.setSettled(targets, true)

            #expect(await service.settleAttempts == ["a", "b"])
            #expect(await service.settledIDs == ["a"])
            #expect(await service.historyRequests == 1)
            #expect(coordinator.historyError == PiRuntimeError.processExited(nil).localizedDescription)
        }

        @Test(arguments: ["docked", "detached"], [false, true])
        func openingACompletedThreadAcknowledgesItsResult(surface: String, fromLink: Bool) async {
            let service = CoordinatorTestChatService()
            var thread = Self.threadSummary(id: "history-thread")
            thread.isUnread = true
            thread.lastResponseAt = Date(timeIntervalSince1970: 1_700_000_000)
            thread.lastItemSeq = 3
            await service.setListedSummary(thread)
            let settings = AppSettings()
            settings.currentWorkspace = Self.workspace(name: "Unread Completion")
            let coordinator = ChatCoordinator(service: service, settings: settings)
            await coordinator.refreshHistory()
            await coordinator.refreshHistory()
            #expect(coordinator.history.first?.hasUnseenCompletion == true)
            #expect(await service.acknowledgedSequences.isEmpty)

            let selectedThread = fromLink ? Self.threadSummary(id: thread.id) : thread
            if surface == "detached" {
                _ = await coordinator.openHistoryThreadInDetachedWindow(selectedThread)
            } else {
                _ = await coordinator.openHistoryThread(selectedThread)
            }
            #expect(await service.acknowledgedSequences == [3])
            #expect(coordinator.history.first?.hasUnseenCompletion == false)
            await coordinator.refreshHistory()
            #expect(coordinator.history.first?.hasUnseenCompletion == false)
            #expect(coordinator.history.first?.lastResponseAt == thread.lastResponseAt)
        }

        @Test
        func openingAnAlreadyDetachedCompletionAcknowledgesWithoutMovingIt() async {
            let service = CoordinatorTestChatService()
            var thread = Self.threadSummary(id: "history-thread")
            thread.isUnread = true
            thread.lastItemSeq = 3
            await service.setListedSummary(thread)
            let settings = AppSettings()
            settings.currentWorkspace = Self.workspace(name: "Detached Completion")
            let coordinator = ChatCoordinator(service: service, settings: settings)
            let dockedID = coordinator.dockedSessionID
            let detachedID = await coordinator.openHistoryThreadInDetachedWindow(thread)
            #expect(await service.acknowledgedSequences == [3])
            thread.isUnread = true
            await service.setListedSummary(thread)
            await coordinator.refreshHistory()
            #expect(coordinator.history.first?.hasUnseenCompletion == true)

            #expect(await coordinator.openHistoryThread(thread, showDockedSidebar: false) == detachedID)
            #expect(await service.acknowledgedSequences == [3, 3])
            #expect(coordinator.history.first?.hasUnseenCompletion == false)
            #expect(coordinator.dockedSessionID == dockedID)
            #expect(!coordinator.isDockedVisible)
        }

        @Test(arguments: [false, true])
        func failedRestorationOnlyAcknowledgesACompletionAfterSuccessfulRetry(detached: Bool) async {
            let service = CoordinatorTestChatService()
            var thread = Self.threadSummary(id: "history-thread")
            thread.isUnread = true
            thread.lastItemSeq = 3
            await service.setListedSummary(thread)
            await service.failRestoration()
            let settings = AppSettings()
            settings.currentWorkspace = Self.workspace(name: "Failed Open")
            let coordinator = ChatCoordinator(service: service, settings: settings)
            await coordinator.refreshHistory()
            let sessionID = if detached {
                await coordinator.openHistoryThreadInDetachedWindow(thread)
            } else {
                await coordinator.openHistoryThread(thread)
            }
            #expect(await service.acknowledgedSequences.isEmpty)
            #expect(coordinator.history.first?.hasUnseenCompletion == true)
            guard let session = coordinator.session(for: sessionID) else {
                Issue.record("Missing failed session")
                return
            }
            await service.failRestoration(false)
            await coordinator.restoreSession(session)
            #expect(await service.acknowledgedSequences == [3])
            #expect(coordinator.history.first?.hasUnseenCompletion == false)
        }

        @Test
        func aSettledRunRefreshesCompletionEvenWhileTheHistoryViewIsHidden() async {
            let service = CoordinatorTestChatService()
            var thread = Self.threadSummary(id: "history-thread")
            thread.lastItemSeq = 1
            await service.setListedSummary(thread)
            let settings = AppSettings()
            settings.currentWorkspace = Self.workspace(name: "Background Completion")
            let coordinator = ChatCoordinator(service: service, settings: settings)
            await coordinator.refreshHistory()
            await waitUntil { await service.isObservingThreads }

            thread.isUnread = true
            thread.lastItemSeq = 3
            thread.lastResponseAt = .now
            await service.setListedSummary(thread)
            await service.finishBackgroundRun(notify: true)
            await waitUntil { await MainActor.run { coordinator.history.first?.hasUnseenCompletion == true } }
            #expect(coordinator.history.first?.lastResponseAt == thread.lastResponseAt)
            #expect(await service.acknowledgedSequences.isEmpty)
        }

        @Test
        func aLateOpenAcknowledgementDoesNotHideANewerCompletion() async {
            let service = CoordinatorTestChatService()
            var thread = Self.threadSummary(id: "history-thread")
            thread.isUnread = true
            thread.lastItemSeq = 1
            await service.setListedSummary(thread)
            await service.blockReadAcknowledgement()
            let settings = AppSettings()
            settings.currentWorkspace = Self.workspace(name: "Newer Completion")
            let coordinator = ChatCoordinator(service: service, settings: settings)
            await coordinator.refreshHistory()
            await waitUntil { await service.isObservingThreads }
            let opened = Task { await coordinator.openHistoryThread(thread) }
            await waitUntil { await service.isReadAcknowledgementWaiting }

            thread.lastItemSeq = 3
            await service.setListedSummary(thread)
            await service.finishBackgroundRun(notify: true)
            await waitUntil { await MainActor.run { coordinator.history.first?.lastItemSeq == 3 } }
            await service.releaseReadAcknowledgement()
            _ = await opened.value
            #expect(coordinator.history.first?.hasUnseenCompletion == true)
            #expect(await service.acknowledgedSequences == [1])
        }

        @Test
        func reloadingAfterABackgroundRunKeepsTheModelPickedForTheNextMessage() async {
            let service = CoordinatorTestChatService()
            await service.saveInitialHistory()
            let session = ChatSessionController(backendThreadID: "history-thread", service: service, settings: AppSettings())
            session.selectModel("picked-model")
            await service.finishBackgroundRun(notify: false)
            session.turnControl.runtimeState = Self.settled()
            await session.synchronizeThread()
            #expect(session.timeline.messages.last?.text == "Saved result")
            #expect(session.composer.selectedModelID == "picked-model")
        }

        @Test
        func anotherThreadsActivityNeverReloadsThisView() async {
            let service = CoordinatorTestChatService()
            await service.saveInitialHistory()
            let session = ChatSessionController(backendThreadID: "history-thread", service: service, settings: AppSettings())
            let settled = Self.settled()
            session.turnControl.runtimeState = settled
            await session.synchronizeThread()
            #expect(session.timeline.messages.map(\.text) == ["Original"])
            // History moved on, but this thread's settled run is the one already shown: nothing reloads.
            await service.finishBackgroundRun(notify: false)
            await session.synchronizeThread()
            #expect(session.timeline.messages.map(\.text) == ["Original"])
        }

        @Test
        func staleHistoryReadCannotReplaceANewerBackgroundResult() async {
            let service = CoordinatorTestChatService()
            await service.saveInitialHistory()
            let session = ChatSessionController(backendThreadID: "history-thread", service: service, settings: AppSettings())
            session.turnControl.runtimeState = Self.settled()
            await service.blockNextHistoryRead()
            let stale = Task { await session.synchronizeThread() }
            await waitUntil { await service.isHistoryReadWaiting }
            await service.finishBackgroundRun(notify: false)
            session.turnControl.runtimeState = Self.settled()
            await session.synchronizeThread()
            #expect(session.timeline.messages.last?.text == "Saved result")
            await service.releaseHistoryRead()
            await stale.value
            #expect(session.timeline.messages.map(\.text) == ["Original", "Delegated request", "Saved result"])
        }

        private static func settled() -> ChatRuntimeState {
            ChatRuntimeState(threadID: "history-thread", accountID: "local", turnID: .v7(), approvals: [], status: "settled")
        }

        @Test(arguments: ["runtime", "docked", "detached"])
        func completedBackgroundRunRefreshesAnAlreadyLoadedSession(surface: String) async {
            let service = CoordinatorTestChatService()
            await service.saveInitialHistory()
            let coordinator = ChatCoordinator(service: service, settings: AppSettings())
            let thread = Self.threadSummary(id: "history-thread")
            let id = await coordinator.openHistoryThread(thread)
            guard let session = coordinator.session(for: id) else {
                Issue.record("Missing loaded session")
                return
            }
            #expect(session.timeline.messages.map(\.text) == ["Original"])
            await waitUntil { await service.isObservingThreads }
            // The running snapshot has coalesced away; only the settled state arrives.
            await service.finishBackgroundRun(notify: true, accountID: session.accountID ?? "local")
            if surface == "docked" {
                #expect(await coordinator.openHistoryThread(thread) == id)
            } else if surface == "detached" {
                #expect(await coordinator.openHistoryThreadInDetachedWindow(thread) == id)
            }
            await waitUntil { await MainActor.run { session.timeline.messages.count == 3 } }
            #expect(session.timeline.messages.map(\.text) == ["Original", "Delegated request", "Saved result"])
            #expect(!session.turnControl.isGenerating)
            #expect(session.errorMessage == nil)
        }

        @Test
        func workspaceSwitchWithinAccountKeepsTheSameChatAndGeneration() async {
            let service = TestChatService(mode: .blockBeforeOutput)
            let settings = AppSettings()
            settings.currentWorkspace = Self.workspace(name: "First")
            let coordinator = ChatCoordinator(service: service, settings: settings)
            let original = coordinator.dockedSession
            original.composer.draft = "Continue across workspaces"
            original.sendDraft()
            await waitUntil { await MainActor.run { original.turnControl.activeTurnID != nil } }
            let workspace = Self.workspace(name: "Second")
            settings.currentWorkspace = workspace
            coordinator.activateWorkspace(workspace)
            #expect(coordinator.dockedSession === original)
            #expect(original.turnControl.isGenerating)
            #expect(await service.interruptCount == 0)
            await service.completeBlockedTurn()
            await waitUntil { await MainActor.run { !original.hasPendingGenerationWork } }
            #expect(original.isBoundToCurrentAccount)
        }

        @Test
        func replacingDockedChatRemovesPreviousSession() {
            let service = CoordinatorTestChatService()
            let coordinator = ChatCoordinator(service: service)
            let previousID = coordinator.dockedSessionID

            coordinator.showsHistory = true
            coordinator.newDockedChat()

            #expect(!coordinator.showsHistory)
            #expect(coordinator.dockedSessionID != previousID)
            #expect(coordinator.session(for: previousID) == nil)
            #expect(coordinator.sessions.count == 1)
        }

        @Test
        func sendingInNewDockedChatShowsItAndSubmitsThePrompt() async {
            let service = CoordinatorTestChatService()
            let settings = AppSettings()
            settings.currentWorkspace = Self.workspace(name: "Share")
            let coordinator = ChatCoordinator(service: service, settings: settings)
            let previousID = coordinator.dockedSessionID
            coordinator.showsHistory = true

            coordinator.sendInNewDockedChat("Export the summary")

            #expect(coordinator.isDockedVisible)
            #expect(!coordinator.showsHistory)
            #expect(coordinator.dockedSessionID != previousID)
            // Submitted at the click, so the context is the meeting selected then, not after models load.
            #expect(coordinator.dockedSession.turnControl.isGenerating)
            await waitUntil { await !service.sentTextBlocks.isEmpty }
            #expect(await service.sentTextBlocks.first?.joined().contains("Export the summary") == true)
        }

        @Test
        func dockedChatStartsHiddenAndCanBeShownAndHidden() {
            let coordinator = ChatCoordinator(service: CoordinatorTestChatService())

            #expect(!coordinator.isDockedVisible)
            coordinator.showDocked()
            #expect(coordinator.isDockedVisible)
            coordinator.hideDocked()
            #expect(!coordinator.isDockedVisible)
        }

        /// The full-screen chat hides the side panel in the view; leaving it shows the panel as the user left it.
        @Test(arguments: [false, true])
        func fullScreenNewChatKeepsTheSidePanelChoice(wasVisible: Bool) {
            let coordinator = ChatCoordinator(service: CoordinatorTestChatService())
            if wasVisible { coordinator.showDocked() }

            coordinator.enterFullScreen(workspaceID: nil)
            coordinator.newDockedChat(showDockedSidebar: false)

            #expect(coordinator.isDockedVisible == wasVisible)
        }

        @Test(arguments: [false, true])
        func fullScreenHistorySelectionKeepsTheSidePanelChoice(wasVisible: Bool) async {
            let coordinator = ChatCoordinator(service: CoordinatorTestChatService())
            if wasVisible { coordinator.showDocked() }

            coordinator.enterFullScreen(workspaceID: nil)
            let selectedID = await coordinator.openHistoryThread(
                Self.threadSummary(id: "full-screen-history"),
                showDockedSidebar: false
            )

            #expect(coordinator.session(for: selectedID)?.backendThreadID == "full-screen-history")
            #expect(coordinator.isDockedVisible == wasVisible)
        }

        @Test
        func relatedThreadStopPausesTheDetachedSessionsQueue() async throws {
            let service = TestChatService(mode: .blockBeforeOutput)
            let settings = TestChatFixtures.appSettings()
            settings.currentWorkspace = Self.workspace(name: "Related Stop")
            let coordinator = ChatCoordinator(service: service, settings: settings)
            let child = coordinator.dockedSession
            child.composer.draft = "Start"
            child.sendDraft()
            try #require(await pollUntil { child.turnControl.activeTurnID != nil })
            let threadID = try #require(child.backendThreadID)
            child.composer.draft = "Next"
            child.sendDraft(mode: .queue)
            _ = coordinator.popOutDocked()
            await coordinator.stopThread(threadID)
            let queueWasPaused = child.turnControl.isQueuePaused
            if !queueWasPaused { child.stop() }
            #expect(queueWasPaused)
            try #require(await pollUntil { !child.turnControl.isGenerating && !child.turnControl.isTurnCleanupPending })
            #expect(child.turnControl.pendingManualInputs.map(\.text) == ["Next"])
            #expect(await service.sentTextBlocks.count == 1)
            child.resumeQueue()
            try #require(await pollUntil { await service.sentTextBlocks.count == 2 })
            try #require(await pollUntil { child.turnControl.activeTurnID != nil })
            await service.completeBlockedTurn()
            try #require(await pollUntil { !child.hasPendingGenerationWork })
        }

        @Test
        func relatedThreadStopKeepsTheServiceFallbackAndPausesAnyIdleQueue() async throws {
            let service = CoordinatorTestChatService()
            let coordinator = ChatCoordinator(service: service, settings: TestChatFixtures.appSettings())
            await coordinator.stopThread("not-open")
            #expect(await service.interruptedThreadIDs == ["not-open"])
            let id = await coordinator.openHistoryThread(Self.threadSummary(id: "history"))
            let session = try #require(coordinator.session(for: id))
            session.turnControl.pendingManualInputs = [ChatManualSubmission(deliveryMode: .queue, text: "Held", images: [])]
            await coordinator.stopThread("history")
            #expect(session.turnControl.isQueuePaused)
            #expect(session.turnControl.pendingManualInputs.map(\.text) == ["Held"])
            #expect(await service.interruptedThreadIDs == ["not-open", "history"])
        }

        @Test
        func replacingDockedChatKeepsAPausedQueueUntilItIsRemoved() {
            let coordinator = ChatCoordinator(service: TestChatService(mode: .block), settings: AppSettings())
            let session = coordinator.dockedSession
            let queued = ChatManualSubmission(deliveryMode: .queue, text: "Held", images: [])
            session.turnControl.isQueuePaused = true
            session.turnControl.pendingManualInputs = [queued]
            coordinator.newDockedChat()
            #expect(coordinator.session(for: session.id) === session)
            #expect(session.turnControl.pendingManualInputs == [queued])
            session.removePendingInput(id: queued.id)
            #expect(coordinator.session(for: session.id) == nil)
        }

        @Test
        func replacingDockedChatKeepsGeneratingSessionAndReusesItFromHistory() async {
            let service = TestChatService(mode: .block)
            let settings = AppSettings()
            settings.currentWorkspace = Self.workspace(name: "Background")
            let coordinator = ChatCoordinator(service: service, settings: settings)
            let backgroundSession = coordinator.dockedSession

            backgroundSession.composer.draft = "Long-running question"
            backgroundSession.sendDraft()
            await waitUntil {
                await MainActor.run {
                    backgroundSession.turnControl.isGenerating && backgroundSession.backendThreadID == "thread-1"
                }
            }

            coordinator.hideDocked()
            coordinator.newDockedChat()

            #expect(coordinator.session(for: backgroundSession.id) === backgroundSession)
            let reopenedID = await coordinator.openHistoryThread(Self.threadSummary(id: "thread-1"))
            #expect(reopenedID == backgroundSession.id)
            #expect(coordinator.dockedSession === backgroundSession)
            #expect(backgroundSession.turnControl.isGenerating)

            backgroundSession.stop()
            await waitUntil { await MainActor.run { !backgroundSession.turnControl.isGenerating } }
        }

        @Test
        func closingDetachedWindowKeepsGeneratingSessionUntilCompletion() async {
            let service = TestChatService(mode: .block)
            let settings = AppSettings()
            settings.currentWorkspace = Self.workspace(name: "Detached Background")
            let coordinator = ChatCoordinator(service: service, settings: settings)
            let backgroundSession = coordinator.dockedSession

            backgroundSession.composer.draft = "Detached question"
            backgroundSession.sendDraft()
            // Thread creation precedes stream registration; wait for the turn before completing it.
            await waitUntil { await MainActor.run { backgroundSession.turnControl.activeTurnID != nil } }

            let detachedID = coordinator.popOutDocked()
            coordinator.detachedWindowClosed(sessionID: detachedID)

            #expect(coordinator.session(for: detachedID) === backgroundSession)
            await service.completeBlockedTurn()
            await waitUntil {
                await MainActor.run { coordinator.session(for: detachedID) == nil }
            }
            await waitUntil { await service.unsubscribedThreadIDs == ["thread-1"] }
        }

        @Test
        func hiddenSessionKeepsFollowUpWhenOriginalTurnFinishesDuringSteer() async {
            let service = CoordinatorTestChatService(blocksTurn: true, delaysSteer: true)
            let settings = TestChatFixtures.appSettings()
            settings.currentWorkspace = Self.workspace(name: "Background Follow-up")
            let coordinator = ChatCoordinator(service: service, settings: settings)
            let backgroundSession = coordinator.dockedSession
            backgroundSession.deliveryMode = .steer

            backgroundSession.composer.draft = "Original question"
            backgroundSession.sendDraft()
            await waitUntil {
                await MainActor.run {
                    backgroundSession.turnControl.isGenerating && backgroundSession.backendThreadID == "new-thread"
                }
            }

            backgroundSession.composer.draft = "Follow-up question"
            backgroundSession.sendDraft()
            await waitUntil { await service.isSteerWaiting }
            coordinator.newDockedChat()

            await service.completeBlockedTurn()
            await waitUntil { await MainActor.run { !backgroundSession.turnControl.isGenerating } }
            #expect(coordinator.session(for: backgroundSession.id) === backgroundSession)

            await service.resumeDelayedSteer()
            #expect(await pollUntil { !backgroundSession.hasPendingGenerationWork })
            #expect(coordinator.session(for: backgroundSession.id) === backgroundSession)
            #expect(backgroundSession.composer.draft == "Follow-up question")
            #expect(coordinator.detachedSessionIDs.isEmpty)
            #expect(await service.steeredTextBlocks == [["Follow-up question"]])
            #expect(await service.sentTextBlocks == [["Original question"]])
        }

        @Test
        func hiddenStoppedSessionIsRemovedAfterStopCleanupCompletes() async {
            let service = TestChatService(mode: .block)
            let settings = AppSettings()
            settings.currentWorkspace = Self.workspace(name: "Stopped Background")
            let coordinator = ChatCoordinator(service: service, settings: settings)
            let backgroundSession = coordinator.dockedSession

            backgroundSession.composer.draft = "Stop this question"
            backgroundSession.sendDraft()
            await waitUntil {
                await MainActor.run { backgroundSession.turnControl.activeTurnID != nil }
            }

            backgroundSession.stop()
            coordinator.newDockedChat()

            await waitUntil {
                await MainActor.run { coordinator.session(for: backgroundSession.id) == nil }
            }
            #expect(await service.unsubscribedThreadIDs == ["thread-1"])
            #expect(await service.interruptCount == 1)
        }

        @Test
        func failedPreThreadHiddenSessionKeepsItsRecoverableInputs() async {
            let service = CoordinatorTestChatService(delaysAndFailsThreadStart: true)
            let settings = AppSettings()
            settings.currentWorkspace = Self.workspace(name: "Failed Background")
            let coordinator = ChatCoordinator(service: service, settings: settings)
            let backgroundSession = coordinator.dockedSession

            backgroundSession.composer.draft = "Original question"
            backgroundSession.sendDraft()
            await waitUntil { await service.isThreadStartWaiting }

            backgroundSession.composer.draft = "Queued follow-up"
            backgroundSession.sendDraft()
            coordinator.newDockedChat()
            #expect(coordinator.session(for: backgroundSession.id) === backgroundSession)

            await service.resumeThreadStart()
            #expect(await pollUntil { !backgroundSession.hasPendingGenerationWork })
            #expect(coordinator.session(for: backgroundSession.id) === backgroundSession)
            #expect(coordinator.unstartedSessions.contains { $0.id == backgroundSession.id })
            #expect(backgroundSession.hasRetryableSubmission)
            #expect(backgroundSession.turnControl.pendingManualInputs.first?.text == "Queued follow-up")
            #expect(backgroundSession.backendThreadID == nil)
            #expect(await service.sentTextBlocks.isEmpty)
        }

        @Test(arguments: [false, true])
        func freshActionPreservesSubmittedComposerUntilAcceptance(cancelsOriginal: Bool) async throws {
            let service = CoordinatorTestChatService(delaysAndFailsThreadStart: true)
            let settings = TestChatFixtures.appSettings()
            settings.currentWorkspace = Self.workspace(name: "Pending Acceptance")
            let coordinator = ChatCoordinator(service: service, settings: settings)
            let previous = coordinator.dockedSession
            let referenceID = UUID.v7()
            previous.composer.draft = "Unaccepted work"
            previous.composer.selectedMeetingReferenceIDs = [referenceID]
            previous.sendDraft()
            try #require(await pollUntil { await service.isThreadStartWaiting })
            #expect(!previous.composer.hasComposerContent)
            #expect(previous.backendThreadID == nil)

            coordinator.sendInNewDockedChat("Create Canvas")
            coordinator.dockedSession.stop()
            if cancelsOriginal { previous.stop() }
            await service.resumeThreadStart()
            try #require(await pollUntil { !previous.hasPendingGenerationWork })

            #expect(!coordinator.detachedSessionIDs.contains(previous.id))
            #expect(coordinator.session(for: previous.id) === previous)
            #expect(previous.composer.draft == "Unaccepted work")
            #expect(previous.composer.selectedMeetingReferenceIDs == [referenceID])
            #expect(!previous.turnControl.isReleased)
            coordinator.detachedWindowClosed(sessionID: previous.id)
        }

        @Test
        func poppingOutDockedChatHidesSidebarAndCreatesReplacementSession() {
            let coordinator = ChatCoordinator(service: CoordinatorTestChatService())
            let previousID = coordinator.dockedSessionID

            let poppedOutID = coordinator.popOutDocked()

            #expect(poppedOutID == previousID)
            #expect(coordinator.detachedSessionIDs.contains(previousID))
            #expect(coordinator.dockedSessionID != previousID)
            #expect(!coordinator.isDockedVisible)
        }

        @Test(arguments: [false, true])
        func historyReattachesTheLearningPromptsOriginWithoutLosingItsDraft(hasActiveReply: Bool) async throws {
            let service = CoordinatorTestChatService(blocksTurn: hasActiveReply)
            let settings = TestChatFixtures.appSettings()
            settings.currentWorkspace = Self.workspace(name: "Learning origin")
            let coordinator = ChatCoordinator(service: service, settings: settings)
            #expect(coordinator.dockedLocation == .chatDraft(accountID: coordinator.dockedSession.accountID, sessionID: coordinator.dockedSessionID))
            let thread = Self.threadSummary(id: "learning-origin")
            _ = await coordinator.openHistoryThread(thread, showDockedSidebar: false)
            let previous = coordinator.dockedSession
            let location = coordinator.dockedLocation
            if hasActiveReply {
                previous.composer.draft = "Original prompt"
                previous.sendDraft()
                try #require(await pollUntil { previous.turnControl.activeTurnID != nil })
            }
            let originalTurnID = previous.turnControl.activeTurnID
            previous.composer.draft = "Unsent work"
            let navigation = MainWindowNavigation(openMainWindow: {})
            navigation.resetNavigationHistory(to: location)
            navigation.recordNavigation(to: .chat)

            coordinator.sendInNewDockedChat("Learning prompt", showDockedSidebar: false)
            let learningSession = coordinator.dockedSession
            coordinator.dockedSession.stop()
            #expect(!coordinator.detachedSessionIDs.contains(previous.id))
            await navigation.goBack(validatingWith: { destination in
                guard case let .chatThread(accountID, threadID) = destination else { return false }
                return await coordinator.canRestoreThread(id: threadID, accountID: accountID)
            }, restoringWith: { _ in })
            #expect(navigation.currentLocation == location)

            let restoredID = await coordinator.openHistoryThread(thread, showDockedSidebar: false, reattachDetachedSession: true)
            coordinator.detachedWindowClosed(sessionID: restoredID)

            #expect(restoredID == previous.id)
            #expect(coordinator.dockedSession === previous)
            #expect(coordinator.dockedLocation == location)
            #expect(!coordinator.detachedSessionIDs.contains(previous.id))
            #expect(previous.composer.draft == "Unsent work")
            #expect(!previous.turnControl.isReleased)
            #expect(navigation.canGoForward)
            if hasActiveReply {
                #expect(previous.turnControl.activeTurnID == originalTurnID)
                #expect(previous.hasPendingGenerationWork)
                await service.yieldBlockedEvent(.delta(itemID: "reply", text: "Still streaming"))
                try #require(await pollUntil { previous.timeline.messages.contains { $0.text.contains("Still streaming") } })
                await service.completeBlockedTurn()
                try #require(await pollUntil { !previous.hasPendingGenerationWork })
                #expect(previous.composer.draft == "Unsent work")
            }

            // Going Forward must not discard the draft, and the closing window may report after navigation has moved on.
            _ = await coordinator.openHistoryThread(Self.threadSummary(id: "another-thread"), showDockedSidebar: false)
            coordinator.detachedWindowClosed(sessionID: previous.id)
            #expect(coordinator.session(for: previous.id) === previous)
            #expect(!previous.turnControl.isReleased)
            _ = await coordinator.openHistoryThread(thread, showDockedSidebar: false)
            #expect(coordinator.dockedSession === previous)
            #expect(previous.composer.draft == "Unsent work")
            try #require(await pollUntil { !learningSession.hasPendingGenerationWork })
        }

        @Test
        func detachedHistorySelectionStaysDetached() async {
            let service = CoordinatorTestChatService()
            let coordinator = ChatCoordinator(service: service)
            let originalDockedID = coordinator.dockedSessionID
            let currentWindowID = coordinator.newDetachedChat()
            let thread = Self.threadSummary(id: "history-thread")

            let selectedID = await coordinator.openHistoryThreadInDetachedWindow(thread)

            #expect(selectedID != currentWindowID)
            #expect(coordinator.detachedSessionIDs.contains(selectedID))
            #expect(coordinator.session(for: selectedID)?.backendThreadID == thread.id)
            #expect(coordinator.dockedSessionID == originalDockedID)
            #expect(!coordinator.isDockedVisible)
            // The sidebar checks this before switching the main area, so a detached thread leaves it alone.
            #expect(coordinator.detachedSessionID(showingThread: thread.id) == selectedID)
            #expect(coordinator.detachedSessionID(showingThread: "other-thread") == nil)
        }

        @Test(arguments: [false, true])
        func agentPanelFollowsTheWindowThatDisplaysItsThread(settings: Bool) async throws {
            let coordinator = ChatCoordinator(service: CoordinatorTestChatService(), settings: TestChatFixtures.appSettings())
            _ = await coordinator.openHistoryThread(Self.threadSummary(id: "agent-a"))
            let main = coordinator.dockedSession
            main.composer.draft = "Main window draft"
            let thread = Self.threadSummary(id: "agent-b")
            let detached = await coordinator.openHistoryThreadInDetachedWindow(thread)
            let session = try #require(coordinator.session(for: detached))
            session.composer.draft = "Unsent work"
            let panel = DahliaBotPanelModel(service: ChatSessionEngine(runtime: PiRuntimeService()), runtime: PiRuntimeService())
            panel.open(agentID: "a", tab: .events)

            await panel.open(
                agentID: "b",
                thread: thread,
                tab: settings ? .settings : nil,
                using: coordinator,
                isCurrent: { true }
            )

            if settings {
                #expect(coordinator.dockedSession === session)
                #expect(panel.agentID == "b" && panel.tab == .settings)
                #expect(!coordinator.detachedSessionIDs.contains(detached))
                coordinator.detachedWindowClosed(sessionID: detached)
                #expect(!session.turnControl.isReleased && session.composer.draft == "Unsent work")
                #expect(coordinator.detachedSessionIDs.isEmpty)
                #expect(!coordinator.detachedSessionIDs.contains(main.id))
                #expect(coordinator.session(for: main.id) === main)
                #expect(!main.turnControl.isReleased && main.composer.draft == "Main window draft")
                _ = await coordinator.openHistoryThread(Self.threadSummary(id: "agent-a"), reattachDetachedSession: true)
                #expect(coordinator.dockedSession === main && main.composer.draft == "Main window draft")
                #expect(coordinator.session(for: session.id) === session && session.composer.draft == "Unsent work")
            } else {
                #expect(coordinator.dockedSession === main)
                #expect(panel.agentID == "a" && panel.tab == .events)
                #expect(coordinator.detachedSessionIDs.contains(detached))
                #expect(main.composer.draft == "Main window draft")
            }
        }

        @Test(arguments: ["detached", "new"], ["draft", "references", "image", "preparing", "queued", "running", "empty"])
        func agentSettingsPreservesDisplacedChatsWithoutOpeningWindows(target: String, work: String) async throws {
            let service = CoordinatorTestChatService(blocksTurn: work == "running")
            let coordinator = ChatCoordinator(service: service, settings: TestChatFixtures.appSettings())
            let previous = coordinator.dockedSession
            let thread = Self.threadSummary(id: "agent-target")
            if target == "detached" { _ = await coordinator.openHistoryThreadInDetachedWindow(thread) }
            switch work {
            case "draft": previous.composer.draft = "Unsent question"
            case "references": previous.composer.selectedMeetingReferenceIDs = [.v7()]
            case "image": previous.composer.attachedImages = [ChatImageAttachment(data: Data([1]), mimeType: "image/png")]
            case "preparing": previous.composer.pendingImagePreparationCount = 1
            case "queued": previous.turnControl.pendingManualInputs = [ChatManualSubmission(deliveryMode: .queue, text: "Queued", images: [])]
            case "running":
                previous.composer.draft = "Running question"
                previous.sendDraft()
                try #require(await pollUntil { previous.turnControl.activeTurnID != nil })
            default: break
            }
            defer { previous.composer.pendingImagePreparationCount = 0 }
            if work != "running" { #expect(previous.backendThreadID == nil) }
            let panel = DahliaBotPanelModel(service: ChatSessionEngine(runtime: PiRuntimeService()), runtime: PiRuntimeService())
            await panel.open(agentID: "target", thread: thread, tab: .settings, using: coordinator, isCurrent: { true })
            #expect(panel.agentID == "target" && panel.tab == .settings)
            #expect(coordinator.detachedSessionIDs.isEmpty)
            if work != "empty", work != "running" { #expect(coordinator.unstartedSessions.contains { $0.id == previous.id }) }
            #expect(previous.turnControl.isReleased == (work == "empty"))
            switch work {
            case "draft": #expect(previous.composer.draft == "Unsent question")
            case "references": #expect(previous.composer.selectedMeetingReferenceIDs.count == 1)
            case "image": #expect(previous.composer.attachedImages.count == 1)
            case "preparing": #expect(previous.composer.pendingImagePreparationCount == 1)
            case "queued": #expect(previous.turnControl.pendingManualInputs.first?.text == "Queued")
            case "running":
                #expect(previous.hasPendingGenerationWork)
                await service.completeBlockedTurn()
                try #require(await pollUntil { !previous.hasPendingGenerationWork })
                #expect(coordinator.session(for: previous.id) == nil)
            default: break
            }
        }

        @Test func openingSettingsForTheDisplayedAgentDoesNotDetachItsComposer() async {
            let coordinator = ChatCoordinator(service: CoordinatorTestChatService(), settings: TestChatFixtures.appSettings())
            let thread = Self.threadSummary(id: "current")
            _ = await coordinator.openHistoryThread(thread)
            let current = coordinator.dockedSession
            current.composer.draft = "Keep here"
            let panel = DahliaBotPanelModel(service: ChatSessionEngine(runtime: PiRuntimeService()), runtime: PiRuntimeService())
            await panel.open(
                agentID: "current",
                thread: thread,
                tab: .settings,
                using: coordinator,
                isCurrent: { true }
            )
            #expect(coordinator.dockedSession === current && current.composer.draft == "Keep here")
            #expect(coordinator.detachedSessionIDs.isEmpty)
        }

        @Test(arguments: ["navigation", "thread", "cancel"])
        func staleAgentSettingsNavigationCannotReplaceThePanel(action: String) async throws {
            let service = TestChatService(mode: .complete, delaysLoad: true)
            let coordinator = ChatCoordinator(service: service, settings: TestChatFixtures.appSettings())
            let panel = DahliaBotPanelModel(service: ChatSessionEngine(runtime: PiRuntimeService()), runtime: PiRuntimeService())
            panel.open(agentID: "a", tab: .events)
            var current = true
            let open = Task {
                await panel.open(
                    agentID: "b",
                    thread: Self.threadSummary(id: "agent-b"),
                    tab: .settings,
                    using: coordinator,
                    isCurrent: { current }
                )
            }
            try #require(await pollUntil { await service.isLoadWaiting })
            switch action {
            case "navigation": current = false
            case "thread": coordinator.newDockedChat(showDockedSidebar: false)
            default: open.cancel()
            }
            await service.resumeDelayedLoad()
            #expect(await !open.value)
            #expect(panel.agentID == "a" && panel.tab == .events)
        }

        @Test(arguments: ["backToOrigin", "reattachSelection", "close", "replace"])
        func detachedHistorySelectionOwnsItsWindowBeforeLoading(action: String) async throws {
            let service = CoordinatorTestChatService()
            await service.saveInitialHistory()
            let coordinator = ChatCoordinator(service: service, settings: TestChatFixtures.appSettings())
            let origin = Self.threadSummary(id: "origin")
            let originID = await coordinator.openHistoryThread(origin)
            #expect(coordinator.popOutDocked() == originID)

            // The window switches to B synchronously, before ChatView's task can suspend in restoration.
            let selected = Self.threadSummary(id: "selected")
            var windowSessionID = coordinator.selectHistoryThreadInDetachedWindow(selected)
            coordinator.detachedWindowClosed(sessionID: originID)
            let selectedID = windowSessionID
            let session = try #require(coordinator.session(for: selectedID))
            await service.blockNextHistoryRead()
            let loading = Task { await coordinator.restoreSession(session) }
            try #require(await pollUntil { await service.isHistoryReadWaiting })

            switch action {
            case "backToOrigin":
                _ = await coordinator.openHistoryThread(origin, showDockedSidebar: false, reattachDetachedSession: true)
                #expect(coordinator.dockedSession.backendThreadID == origin.id)
                #expect(coordinator.detachedSessionIDs.contains(windowSessionID))
            case "reattachSelection":
                _ = await coordinator.openHistoryThread(selected, showDockedSidebar: false, reattachDetachedSession: true)
                coordinator.detachedWindowClosed(sessionID: windowSessionID)
                #expect(coordinator.dockedSessionID == selectedID)
            case "replace":
                windowSessionID = coordinator.newDetachedChat(replacing: windowSessionID)
                loading.cancel()
            default:
                coordinator.detachedWindowClosed(sessionID: windowSessionID)
                loading.cancel()
            }
            await service.releaseHistoryRead()
            await loading.value

            if action == "backToOrigin" {
                #expect(windowSessionID == selectedID)
                #expect(coordinator.detachedSessionID(showingThread: selected.id) == selectedID)
            } else {
                #expect(coordinator.detachedSessionID(showingThread: selected.id) == nil)
            }
            if action == "reattachSelection" {
                #expect(coordinator.dockedSession === session)
                #expect(!session.turnControl.isReleased)
            } else if action != "backToOrigin" {
                #expect(coordinator.session(for: selectedID) == nil)
                #expect(session.turnControl.isReleased)
            }
            if action == "replace" {
                #expect(windowSessionID != selectedID)
                #expect(coordinator.detachedSessionIDs.contains(windowSessionID))
            }
        }

        @Test
        func reattachedHistoryFinishesLoadingAfterItsDetachedViewIsCancelled() async throws {
            let service = TestChatService(mode: .complete, delaysLoad: true, respectsLoadCancellation: true)
            let coordinator = ChatCoordinator(service: service, settings: TestChatFixtures.appSettings())
            let thread = Self.threadSummary(id: "selected")
            let sessionID = coordinator.selectHistoryThreadInDetachedWindow(thread)
            let session = try #require(coordinator.session(for: sessionID))
            let detachedView = Task { await coordinator.restoreSession(session) }
            try #require(await pollUntil { await service.isLoadWaiting })

            _ = await coordinator.openHistoryThread(thread, showDockedSidebar: false, reattachDetachedSession: true)
            coordinator.detachedWindowClosed(sessionID: sessionID)
            var mainViewStarted = false
            var mainViewFinished = false
            let mainView = Task {
                mainViewStarted = true
                await coordinator.restoreSession(coordinator.dockedSession)
                mainViewFinished = true
            }
            try #require(await pollUntil { mainViewStarted })
            #expect(!mainViewFinished)
            detachedView.cancel()
            await service.resumeDelayedLoad()
            await detachedView.value
            await mainView.value

            #expect(coordinator.dockedSession === session)
            #expect(!session.turnControl.isReleased)
            #expect(!session.turnControl.needsRestore)
            #expect(!session.turnControl.isRestoring)
            #expect(session.timeline.messages.map(\.text) == ["Question", "Final answer"])
            #expect(session.errorMessage == nil)
            #expect(await service.resumedThreadIDs == [thread.id])
            #expect(await service.acquiredThreadLeaseCount == 1)
        }

        @Test
        func replacingDetachedChatReusesWindowSessionSlot() {
            let coordinator = ChatCoordinator(service: CoordinatorTestChatService())
            let previousID = coordinator.newDetachedChat()

            let replacementID = coordinator.newDetachedChat(replacing: previousID)

            #expect(replacementID != previousID)
            #expect(coordinator.session(for: previousID) == nil)
            #expect(coordinator.detachedSessionIDs == [replacementID])
            #expect(coordinator.sessions.count == 2)
        }

        @Test
        func closingDetachedThreadRemovesSessionAndUnsubscribes() async {
            let service = CoordinatorTestChatService()
            let settings = AppSettings()
            settings.currentWorkspace = Self.workspace(name: "Lease")
            let coordinator = ChatCoordinator(service: service, settings: settings)
            let selectedID = await coordinator.openHistoryThreadInDetachedWindow(Self.threadSummary(id: "history-thread"))

            coordinator.detachedWindowClosed(sessionID: selectedID)
            await waitUntil { await service.unsubscribedThreadIDs == ["history-thread"] }

            #expect(coordinator.session(for: selectedID) == nil)
        }

        @Test
        func sessionLookupDoesNotCreateObservedState() {
            let coordinator = ChatCoordinator(service: CoordinatorTestChatService())
            let sessionCount = coordinator.sessions.count

            let session = coordinator.session(for: ChatSessionID())

            #expect(session == nil)
            #expect(coordinator.sessions.count == sessionCount)
        }

        @Test
        func threadActivityTracksRunningAndUserWaitStates() async throws {
            let service = CoordinatorTestChatService(blocksTurn: true)
            let settings = AppSettings()
            settings.currentWorkspace = Self.workspace(name: "Activity")
            let coordinator = ChatCoordinator(service: service, settings: settings)
            let session = coordinator.dockedSession

            #expect(coordinator.activity(for: "new-thread") == nil)
            session.composer.draft = "Question"
            session.sendDraft()
            await waitUntil { await MainActor.run { coordinator.activity(for: "new-thread") == .running } }
            coordinator.newDockedChat()
            #expect(coordinator.activity(for: "new-thread") == .running)

            let userInput = try #require(Self.userInputRequest())
            await service.yieldBlockedEvent(.userInputRequested(userInput))
            await waitUntil {
                await MainActor.run { coordinator.activity(for: "new-thread") == .waitingForUser }
            }

            await service.yieldBlockedEvent(.approvalResolved(id: userInput.id))
            await waitUntil { await MainActor.run { coordinator.activity(for: "new-thread") == .running } }

            let approval = ChatApprovalRequest(
                id: "approval-1",
                kind: .commandExecution,
                command: "ls"
            )
            await service.yieldBlockedEvent(.approvalRequested(approval))
            await waitUntil {
                await MainActor.run { coordinator.activity(for: "new-thread") == .waitingForUser }
            }

            await service.completeBlockedTurn()
            await waitUntil { await MainActor.run { coordinator.activity(for: "new-thread") == nil } }
        }

        @Test(arguments: [false, true])
        func backgroundThreadBindingSurvivesReleaseInBothHistoryDirections(forward: Bool) async throws {
            let service = CoordinatorTestChatService(blocksTurn: true, delaysThreadStart: true, listsStartedThread: true)
            let settings = TestChatFixtures.appSettings()
            settings.currentWorkspace = Self.workspace(name: "Background binding")
            let navigation = MainWindowNavigation(openMainWindow: {})
            let coordinator = ChatCoordinator(service: service, settings: settings) { account, session, thread in
                navigation.bindChatThread(accountID: account, threadID: thread, sessionID: session)
            }
            let session = coordinator.dockedSession
            var canvasThread: String?
            session.setBackendThreadDidBindHandler(for: .liveCanvas) { canvasThread = $0 }
            navigation.resetNavigationHistory(to: .projects)
            navigation.recordNavigation(to: coordinator.dockedLocation)
            session.composer.draft = "Background question"
            session.sendDraft()
            try #require(await pollUntil { await service.isThreadStartWaiting })
            if forward {
                await navigation.goBack(validatingWith: { _ in true }, restoringWith: { _ in })
            } else {
                navigation.recordNavigation(to: .projects)
            }
            coordinator.newDockedChat(showDockedSidebar: false)
            await service.resumeThreadStart()
            let durable = MainWindowLocation.chatThread(accountID: session.accountID, threadID: "new-thread")
            try #require(await pollUntil {
                canvasThread == "new-thread" && (forward ? navigation.forwardHistory : navigation.backHistory).contains(durable)
            })
            #expect(navigation.currentLocation == .projects && navigation.section == .projects)
            await service.completeBlockedTurn()
            try #require(await pollUntil { coordinator.session(for: session.id) == nil })
            let validate: (MainWindowLocation) async -> Bool = { destination in
                guard case let .chatThread(account, thread) = destination else { return false }
                return await coordinator.canRestoreThread(id: thread, accountID: account)
            }
            if forward {
                await navigation.goForward(validatingWith: validate, restoringWith: { _ in })
            } else {
                await navigation.goBack(validatingWith: validate, restoringWith: { _ in })
            }
            #expect(navigation.currentLocation == durable)
            _ = await coordinator.openHistoryThread(Self.threadSummary(id: "new-thread"), showDockedSidebar: false)
            #expect(coordinator.dockedSession.backendThreadID == "new-thread")
        }

        @Test
        func backgroundThreadAppearsWhenItsBackendThreadStartsAfterHistoryRefresh() async {
            let service = CoordinatorTestChatService(
                blocksTurn: true,
                delaysThreadStart: true,
                listsStartedThread: true
            )
            let settings = AppSettings()
            settings.currentWorkspace = Self.workspace(name: "Delayed Thread")
            let coordinator = ChatCoordinator(service: service, settings: settings)
            let backgroundSession = coordinator.dockedSession

            backgroundSession.composer.draft = "Question"
            backgroundSession.sendDraft()
            await waitUntil { await service.isThreadStartWaiting }

            coordinator.newDockedChat()
            await waitUntil {
                await MainActor.run { coordinator.history.contains { $0.id == "history-thread" } }
            }

            await service.resumeThreadStart()
            await waitUntil {
                await MainActor.run {
                    coordinator.history.contains { $0.id == "new-thread" && $0.title == "Question" }
                        && coordinator.activity(for: "new-thread") == .running
                }
            }

            await service.completeBlockedTurn()
        }

        @Test
        func currentThreadStartDoesNotRefreshHiddenHistory() async {
            let service = CoordinatorTestChatService(blocksTurn: true)
            let settings = AppSettings()
            settings.currentWorkspace = Self.workspace(name: "Current Thread")
            let coordinator = ChatCoordinator(service: service, settings: settings)
            let session = coordinator.dockedSession

            session.composer.draft = "Question"
            session.sendDraft()
            await waitUntil {
                await MainActor.run { session.turnControl.activeTurnID != nil }
            }

            #expect(await service.historyRequests == 0)
            await service.completeBlockedTurn()
        }

        @Test
        func dockedChatsFirstReplyMarksCachedHistoryStaleUntilARefreshStarts() async {
            let service = CoordinatorTestChatService(blocksTurn: true, listsStartedThread: true)
            let settings = AppSettings()
            settings.currentWorkspace = Self.workspace(name: "Hidden Start")
            let coordinator = ChatCoordinator(service: service, settings: settings)
            let session = coordinator.dockedSession
            await coordinator.refreshHistory()
            #expect(coordinator.history.map(\.id) == ["history-thread"])

            session.composer.draft = "Question"
            session.sendDraft()
            await waitUntil { await MainActor.run { session.turnControl.activeTurnID != nil } }
            // Still generating: the service may not have saved the thread yet.
            #expect(!coordinator.isHistoryStale)

            // The reply finishes while no history list watches; the cached, nonempty history lacks the thread.
            await service.completeBlockedTurn()
            await waitUntil { await MainActor.run { !session.hasPendingGenerationWork } }
            #expect(coordinator.isHistoryStale)
            #expect(await service.historyRequests == 1)

            await coordinator.refreshHistory()
            #expect(coordinator.history.map(\.id) == ["new-thread"])
            #expect(!coordinator.isHistoryStale)
        }

        @Test
        func staleHistoryClearsWhenItsRefreshStillOmitsOrFailsToListTheThread() async {
            // The listing never includes the new thread (as when it is beyond the first page).
            let service = CoordinatorTestChatService(blocksTurn: true)
            let settings = AppSettings()
            settings.currentWorkspace = Self.workspace(name: "Unlisted")
            let coordinator = ChatCoordinator(service: service, settings: settings)
            let session = coordinator.dockedSession
            await coordinator.refreshHistory()

            session.composer.draft = "Question"
            session.sendDraft()
            await waitUntil { await MainActor.run { session.turnControl.activeTurnID != nil } }
            await service.completeBlockedTurn()
            await waitUntil { await MainActor.run { !session.hasPendingGenerationWork } }
            #expect(coordinator.isHistoryStale)

            // One catch-up refresh; its result, which still lacks the thread, must not ask for another.
            await coordinator.refreshHistory()
            #expect(coordinator.history.map(\.id) == ["history-thread"])
            #expect(!coordinator.isHistoryStale)
            #expect(await service.historyRequests == 2)
        }

        @Test
        func staleHistoryStaysClearedWhenTheCatchUpRequestFails() async {
            let service = CoordinatorTestChatService(failFirstHistoryRequest: true, blocksTurn: true)
            let settings = AppSettings()
            settings.currentWorkspace = Self.workspace(name: "Failed Catch-up")
            let coordinator = ChatCoordinator(service: service, settings: settings)
            let session = coordinator.dockedSession

            session.composer.draft = "Question"
            session.sendDraft()
            await waitUntil { await MainActor.run { session.turnControl.activeTurnID != nil } }
            await service.completeBlockedTurn()
            await waitUntil { await MainActor.run { !session.hasPendingGenerationWork } }
            #expect(coordinator.isHistoryStale)

            await coordinator.refreshHistory()
            #expect(coordinator.historyError != nil)
            #expect(!coordinator.isHistoryStale)
        }

        @Test
        func detachedThreadAppearsWhenItsBackendThreadStarts() async throws {
            let service = CoordinatorTestChatService(
                blocksTurn: true,
                delaysThreadStart: true,
                listsStartedThread: true
            )
            let settings = AppSettings()
            settings.currentWorkspace = Self.workspace(name: "Detached Thread")
            let coordinator = ChatCoordinator(service: service, settings: settings)
            let sessionID = coordinator.newDetachedChat()
            let session = try #require(coordinator.session(for: sessionID))

            session.composer.draft = "Detached question"
            session.sendDraft()
            await waitUntil { await service.isThreadStartWaiting }

            await service.resumeThreadStart()
            await waitUntil {
                await MainActor.run {
                    coordinator.history.contains { $0.id == "new-thread" && $0.title == "Detached question" }
                        && coordinator.activity(for: "new-thread") == .running
                }
            }

            await service.completeBlockedTurn()
        }

        @Test
        func olderRefreshCannotEraseNewerSettledHistory() async {
            let service = DelayedHistoryChatService()
            let coordinator = ChatCoordinator(service: service, settings: AppSettings())
            let older = Task { await coordinator.refreshHistory() }
            await waitUntil { await service.hasBlockedRequest }
            await coordinator.refreshHistory()
            #expect(coordinator.settledHistory.map(\.id) == ["settled-history"])
            #expect(coordinator.settledCursor == "more-settled")

            await service.releaseBlockedRequest()
            await older.value
            #expect(coordinator.settledHistory.map(\.id) == ["settled-history"])
            #expect(coordinator.settledCursor == "more-settled")
            #expect(coordinator.settledCount == 26)
        }

        @Test
        func settledPaginationDoesNotOverlap() async {
            let service = DelayedHistoryChatService(blocksFirstHistory: false)
            let coordinator = ChatCoordinator(service: service, settings: AppSettings())
            await coordinator.refreshHistory()
            await service.blockNextSettledRead()
            let first = Task { await coordinator.loadMoreSettled() }
            await waitUntil { await service.hasBlockedSettledRequest }
            await coordinator.loadMoreSettled()
            #expect(await service.settledRequests == 2)
            await service.releaseSettledRead()
            await first.value
            #expect(coordinator.settledCursor == nil)
            #expect(!coordinator.isLoadingSettled)
        }

        @Test
        func refreshingHistoryRetriesFailedRequest() async {
            let service = CoordinatorTestChatService(failFirstHistoryRequest: true)
            let settings = AppSettings()
            let coordinator = ChatCoordinator(service: service, settings: settings)
            let workspace = WorkspaceRecord(
                id: .v7(),
                path: "/tmp/coordinator-test-workspace",
                name: "Coordinator Test",
                createdAt: .now,
                lastOpenedAt: .now
            )
            settings.currentWorkspace = workspace
            coordinator.hideDocked()
            coordinator.activateWorkspace(workspace)

            await coordinator.refreshHistory()
            #expect(coordinator.historyError != nil)

            await coordinator.refreshHistory()
            #expect(coordinator.historyError == nil)
            #expect(coordinator.history.map(\.id) == ["history-thread"])
        }

        @Test
        func dockedAndDetachedSessionsShareLatestScreenContext() async throws {
            let service = CoordinatorTestChatService()
            let settings = AppSettings()
            let workspace = Self.workspace(name: "Shared Context")
            settings.currentWorkspace = workspace
            let coordinator = ChatCoordinator(service: service, settings: settings)
            let firstDraft = DraftMeeting(id: UUID.v7(), title: "First draft")
            coordinator.updateCurrentContext(
                workspaceID: workspace.id,
                meetingID: nil,
                draftMeeting: firstDraft,
                dbQueue: nil
            )

            coordinator.dockedSession.composer.draft = "First question"
            coordinator.dockedSession.sendDraft()
            await waitUntil { await MainActor.run { !coordinator.dockedSession.turnControl.isGenerating } }

            let detachedID = coordinator.newDetachedChat()
            let detachedSession = try #require(coordinator.session(for: detachedID))
            coordinator.updateCurrentContext(
                workspaceID: workspace.id,
                meetingID: nil,
                draftMeeting: DraftMeeting(id: UUID.v7(), title: "Second draft"),
                dbQueue: nil
            )
            detachedSession.composer.draft = "Second question"
            detachedSession.sendDraft()
            await waitUntil { await MainActor.run { !detachedSession.turnControl.isGenerating } }

            let historyID = await coordinator.openHistoryThreadInDetachedWindow(Self.threadSummary(id: "history"))
            let historySession = try #require(coordinator.session(for: historyID))
            coordinator.updateCurrentContext(
                workspaceID: workspace.id,
                meetingID: nil,
                draftMeeting: DraftMeeting(id: UUID.v7(), title: "History draft"),
                dbQueue: nil
            )
            historySession.composer.draft = "History question"
            historySession.sendDraft()
            await waitUntil { await MainActor.run { !historySession.turnControl.isGenerating } }

            let prompts = await service.sentTextBlocks
            #expect(prompts.allSatisfy { $0.count == 2 })
            let contexts = prompts.map { ChatPromptCodec.decodeTextBlocks($0).context }
            #expect(contexts.map { $0?.meetingName } == ["First draft", "Second draft", "History draft"])
        }

        @Test
        func enteringFullScreenClearsImplicitContextFromSharedSession() async {
            let service = CoordinatorTestChatService()
            let settings = AppSettings()
            let workspace = Self.workspace(name: "Cleared Context")
            settings.currentWorkspace = workspace
            let coordinator = ChatCoordinator(service: service, settings: settings)
            coordinator.updateCurrentContext(
                workspaceID: workspace.id,
                meetingID: nil,
                draftMeeting: DraftMeeting(id: UUID.v7(), title: "Previous meeting"),
                dbQueue: nil
            )

            coordinator.dockedSession.composer.draft = "Meeting question"
            coordinator.dockedSession.sendDraft()
            await waitUntil { await MainActor.run { !coordinator.dockedSession.turnControl.isGenerating } }

            coordinator.showDocked()
            #expect(coordinator.isDockedVisible)
            coordinator.enterFullScreen(workspaceID: workspace.id)
            coordinator.dockedSession.composer.draft = "Full-screen question"
            coordinator.dockedSession.sendDraft()
            await waitUntil { await MainActor.run { !coordinator.dockedSession.turnControl.isGenerating } }

            let prompts = await service.sentTextBlocks
            let contextNames = prompts.map { ChatPromptCodec.decodeTextBlocks($0).context?.meetingName }
            #expect(contextNames == ["Previous meeting", nil])
            #expect(coordinator.isDockedVisible)
        }

        private static func threadSummary(id: String) -> ChatThreadSummary {
            ChatThreadSummary(id: id, title: "History", updatedAt: .now)
        }

        private static func userInputRequest() -> ChatUserInputRequest? {
            ChatUserInputRequest(id: "input-1", params: [
                "isBlocking": .bool(true),
                "questions": .array([.object([
                    "header": .string("Answer"),
                    "id": .string("answer"),
                    "isOther": .bool(true),
                    "options": .array([.object([
                        "description": .string("Continue the chat."),
                        "label": .string("Continue"),
                    ])]),
                    "question": .string("How should the chat continue?"),
                ])]),
            ])
        }

        private static func workspace(name: String) -> WorkspaceRecord {
            WorkspaceRecord(
                id: .v7(),
                path: "/tmp/coordinator-\(name)",
                name: name,
                createdAt: .now,
                lastOpenedAt: .now
            )
        }

        private func waitUntil(
            _ predicate: @escaping @Sendable () async -> Bool
        ) async {
            if await pollUntil({ await predicate() }) { return }
            Issue.record("Timed out waiting for coordinator state")
        }
    }

    private actor DelayedHistoryChatService: ChatServicing {
        nonisolated let modelChanges = RevisionSignal()
        private var blockedContinuation: CheckedContinuation<ChatThreadPage, Never>?
        private var didBlock = false

        private var blocksSettledRead = false
        private var settledContinuation: CheckedContinuation<ChatThreadPage, Never>?
        private(set) var settledRequests = 0

        init(blocksFirstHistory: Bool = true) { didBlock = !blocksFirstHistory }
        var hasBlockedSettledRequest: Bool { settledContinuation != nil }
        func blockNextSettledRead() { blocksSettledRead = true }
        func releaseSettledRead() {
            settledContinuation?.resume(returning: ChatThreadPage(threads: [], nextCursor: nil))
            settledContinuation = nil
        }

        var hasBlockedRequest: Bool { blockedContinuation != nil }

        func models(forceRefresh _: Bool) async throws -> [AIModel] { [] }

        func listThreads(cursor _: String?) async throws -> ChatThreadPage {
            if !didBlock {
                didBlock = true
                return await withCheckedContinuation { continuation in
                    blockedContinuation = continuation
                }
            }
            return Self.page()
        }

        func listSettledThreads(cursor _: String?) async throws -> ChatThreadPage {
            settledRequests += 1
            if blocksSettledRead {
                blocksSettledRead = false
                return await withCheckedContinuation { settledContinuation = $0 }
            }
            return ChatThreadPage(
                threads: [.init(id: "settled-history", title: "Settled", updatedAt: .now, settledAt: .now)],
                nextCursor: "more-settled"
            )
        }

        func threadCounts() async throws -> (active: Int, settled: Int) { (1, 26) }

        func releaseBlockedRequest() {
            blockedContinuation?.resume(returning: ChatThreadPage(
                threads: [.init(id: "old-history", title: "Old account", updatedAt: .now)],
                nextCursor: nil
            ))
            blockedContinuation = nil
        }

        func loadThread(id: String) async throws -> ChatThread { Self.thread(id: id) }
        func resumeThread(id: String) async throws -> ChatThread { Self.thread(id: id) }
        func startThread(model _: String?, effort _: String) async throws -> ChatThread {
            Self.thread(id: "new")
        }

        func setThreadName(threadID _: String, name _: String) async {}

        func send(
            threadID _: String,
            inputs _: [AgentInput],
            model _: String?,
            effort _: String
        ) async throws -> AsyncThrowingStream<ChatTurnEvent, any Error> {
            AsyncThrowingStream { $0.finish() }
        }

        func respondToApproval(id _: String, decision _: ChatApprovalDecision) async {}
        func steer(threadID _: String, turnID _: String, inputs _: [AgentInput]) async throws {}
        func interrupt(threadID _: String, turnID _: String) async {}
        func unsubscribe(threadID _: String) async {}

        private static func page() -> ChatThreadPage {
            let thread = ChatThreadSummary(
                id: "history",
                title: "History",
                updatedAt: .now
            )
            return ChatThreadPage(threads: [thread], nextCursor: nil)
        }

        private static func thread(id: String) -> ChatThread {
            ChatThread(id: id, title: "", messages: [], model: nil, reasoningEffort: nil)
        }
    }

    actor CoordinatorTestChatService: ChatServicing {
        nonisolated let modelChanges = RevisionSignal()
        private var failsSettledHistory = false
        private var pagesHistory = false
        func enablePagedHistory() { pagesHistory = true }

        func failSettledHistory(_ fails: Bool) { failsSettledHistory = fails }

        func listSettledThreads(cursor: String?) async throws -> ChatThreadPage {
            if failsSettledHistory { throw PiRuntimeError.processExited(nil) }
            if pagesHistory {
                return ChatThreadPage(
                    threads: [.init(id: cursor == nil ? "settled-first" : "settled-next", title: "Settled", updatedAt: .now)],
                    nextCursor: cursor == nil ? "more-settled" : "last-settled"
                )
            }
            return ChatThreadPage(threads: [], nextCursor: nil)
        }

        private var rejectedSettleIDs: Set<String> = []
        private var rejectsAsBusy = false
        private(set) var settleAttempts: [String] = []
        private(set) var settledIDs: [String] = []

        func rejectSettle(on id: String, busy: Bool) {
            rejectedSettleIDs.insert(id)
            rejectsAsBusy = busy
        }

        func setThreadSettled(id: String, settled: Bool) async throws {
            settleAttempts.append(id)
            if rejectedSettleIDs.contains(id) {
                if rejectsAsBusy {
                    if settled { throw ChatThreadStore.SettleError.threadBusy }
                } else {
                    throw PiRuntimeError.processExited(nil)
                }
            }
            settledIDs.append(id)
        }

        private(set) var interruptedThreadIDs: [String] = []

        func interruptActiveTurn(threadID: String, turnID _: String?) async {
            interruptedThreadIDs.append(threadID)
        }

        private let failFirstHistoryRequest: Bool
        private let blocksTurn: Bool
        private let delaysSteer: Bool
        private let delaysThreadStart: Bool
        private let delaysAndFailsThreadStart: Bool
        private let listsStartedThread: Bool
        private var savedMessages: [ChatMessage]?
        private var blocksNextHistoryRead = false
        private var historyReadWaiter: CheckedContinuation<Void, Never>?
        var isHistoryReadWaiting: Bool { historyReadWaiter != nil }
        func blockNextHistoryRead() { blocksNextHistoryRead = true }
        func releaseHistoryRead() {
            historyReadWaiter?.resume()
            historyReadWaiter = nil
        }

        private var runtimeReader: AsyncStream<[ChatRuntimeState]>.Continuation?

        var isObservingThreads: Bool { runtimeReader != nil }

        func observeThreads() async -> AsyncStream<[ChatRuntimeState]> {
            let (stream, reader) = AsyncStream<[ChatRuntimeState]>.makeStream(bufferingPolicy: .bufferingNewest(1))
            runtimeReader = reader
            reader.yield([])
            return stream
        }

        func saveInitialHistory() { savedMessages = [ChatMessage(role: .user, text: "Original")] }

        func finishBackgroundRun(notify: Bool, accountID: String = "local") {
            savedMessages?.append(ChatMessage(role: .user, text: "Delegated request"))
            savedMessages?.append(ChatMessage(role: .assistant, text: "Saved result"))
            let state = ChatRuntimeState(threadID: "history-thread", accountID: accountID, turnID: .v7(), approvals: [], status: "settled")
            if notify { runtimeReader?.yield([state]) }
        }

        private var historyRequestCount = 0
        private var listedSummary: ChatThreadSummary?
        private var failsRestoration = false
        private var blocksReadAcknowledgement = false
        private var readAcknowledgementWaiter: CheckedContinuation<Void, Never>?
        private(set) var acknowledgedSequences: [Int64] = []

        func setListedSummary(_ summary: ChatThreadSummary) { listedSummary = summary }
        func failRestoration(_ fails: Bool = true) { failsRestoration = fails }
        func blockReadAcknowledgement() { blocksReadAcknowledgement = true }
        var isReadAcknowledgementWaiting: Bool { readAcknowledgementWaiter != nil }
        func releaseReadAcknowledgement() {
            readAcknowledgementWaiter?.resume()
            readAcknowledgementWaiter = nil
        }

        func markThreadSeen(id: String, through seq: Int64) async throws {
            acknowledgedSequences.append(seq)
            if blocksReadAcknowledgement { await withCheckedContinuation { readAcknowledgementWaiter = $0 } }
            if listedSummary?.id == id, let latestSeq = listedSummary?.lastItemSeq, latestSeq <= seq {
                listedSummary?.isUnread = false
            }
        }

        private(set) var threadStartCount = 0
        private var failsNextThreadStart = false
        func failNextThreadStart() { failsNextThreadStart = true }

        private var didStartThread = false
        private var startedThreadName: String?
        private(set) var unsubscribedThreadIDs: [String] = []
        private(set) var sentTextBlocks: [[String]] = []
        private(set) var steeredTextBlocks: [[String]] = []
        private var blockedTurnContinuation: AsyncThrowingStream<ChatTurnEvent, any Error>.Continuation?
        private var delayedSteerContinuation: CheckedContinuation<Void, Never>?
        private var delayedThreadStartContinuation: CheckedContinuation<Void, Never>?

        init(
            failFirstHistoryRequest: Bool = false,
            blocksTurn: Bool = false,
            delaysSteer: Bool = false,
            delaysThreadStart: Bool = false,
            delaysAndFailsThreadStart: Bool = false,
            listsStartedThread: Bool = false
        ) {
            self.failFirstHistoryRequest = failFirstHistoryRequest
            self.blocksTurn = blocksTurn
            self.delaysSteer = delaysSteer
            self.delaysThreadStart = delaysThreadStart
            self.delaysAndFailsThreadStart = delaysAndFailsThreadStart
            self.listsStartedThread = listsStartedThread
        }

        var isSteerWaiting: Bool { delayedSteerContinuation != nil }
        var isThreadStartWaiting: Bool { delayedThreadStartContinuation != nil }
        var historyRequests: Int { historyRequestCount }

        func models(forceRefresh _: Bool) async throws -> [AIModel] {
            [Self.model]
        }

        func listThreads(cursor: String?) async throws -> ChatThreadPage {
            historyRequestCount += 1
            if failFirstHistoryRequest, historyRequestCount == 1 {
                throw PiRuntimeError.processExited(nil)
            }
            if let listedSummary { return ChatThreadPage(threads: [listedSummary], nextCursor: nil) }
            if pagesHistory, cursor != nil {
                return ChatThreadPage(threads: [.init(id: "history-next", title: "Next", updatedAt: .now)], nextCursor: "last-active")
            }
            let threadID = listsStartedThread && didStartThread ? "new-thread" : "history-thread"
            let title = threadID == "new-thread" ? startedThreadName ?? "" : "History"
            return ChatThreadPage(
                threads: [ChatThreadSummary(id: threadID, title: title, updatedAt: .now)],
                nextCursor: pagesHistory ? "more-active" : nil
            )
        }

        func loadThread(id: String) async throws -> ChatThread {
            guard let savedMessages else { return Self.thread(id: id) }
            if blocksNextHistoryRead {
                blocksNextHistoryRead = false
                await withCheckedContinuation { historyReadWaiter = $0 }
            }
            return ChatThread(id: id, title: "History", messages: savedMessages, model: "default-model", reasoningEffort: "medium")
        }

        func resumeThread(id: String) async throws -> ChatThread {
            if failsRestoration { throw PiRuntimeError.processExited(nil) }
            var thread = try await loadThread(id: id)
            thread.lastItemSeq = listedSummary?.lastItemSeq
            return thread
        }

        func startThread(model _: String?, effort: String) async throws -> ChatThread {
            threadStartCount += 1
            if failsNextThreadStart {
                failsNextThreadStart = false
                throw PiRuntimeError.invalidProtocolResponse
            }
            if delaysThreadStart || delaysAndFailsThreadStart {
                await withCheckedContinuation { delayedThreadStartContinuation = $0 }
            }
            if delaysAndFailsThreadStart {
                throw PiRuntimeError.invalidProtocolResponse
            }
            didStartThread = true
            return ChatThread(id: "new-thread", title: "", messages: [], model: "default-model", reasoningEffort: effort)
        }

        func setThreadName(threadID: String, name: String) async {
            if threadID == "new-thread" {
                startedThreadName = name
            }
        }

        func send(
            threadID _: String,
            inputs: [AgentInput],
            model _: String?,
            effort _: String
        ) async throws -> AsyncThrowingStream<ChatTurnEvent, any Error> {
            sentTextBlocks.append(inputs.compactMap(\.textValue))
            return AsyncThrowingStream<ChatTurnEvent, any Error> { continuation in
                if blocksTurn {
                    continuation.yield(.started(turnID: "turn-1"))
                    continuation.yield(.delta(itemID: "item-1", text: "Partial"))
                    blockedTurnContinuation = continuation
                } else {
                    continuation.finish()
                }
            }
        }

        func respondToApproval(id _: String, decision _: ChatApprovalDecision) async {}
        func steer(threadID _: String, turnID _: String, inputs: [AgentInput]) async throws {
            steeredTextBlocks.append(inputs.compactMap(\.textValue))
            if delaysSteer {
                await withCheckedContinuation { delayedSteerContinuation = $0 }
            }
        }

        func interrupt(threadID _: String, turnID _: String) async {}

        func completeBlockedTurn() {
            blockedTurnContinuation?.yield(.completed(itemID: nil, text: nil))
            blockedTurnContinuation?.finish()
            blockedTurnContinuation = nil
        }

        func yieldBlockedEvent(_ event: ChatTurnEvent) {
            blockedTurnContinuation?.yield(event)
        }

        func resumeDelayedSteer() {
            delayedSteerContinuation?.resume()
            delayedSteerContinuation = nil
        }

        func resumeThreadStart() {
            delayedThreadStartContinuation?.resume()
            delayedThreadStartContinuation = nil
        }

        func unsubscribe(threadID: String) async {
            unsubscribedThreadIDs.append(threadID)
        }

        private static func thread(id: String) -> ChatThread {
            ChatThread(id: id, title: "History", messages: [], model: "default-model", reasoningEffort: "medium")
        }

        private static let model = AIModel(
            id: "default",
            model: "default-model",
            displayName: "Default",
            description: "",
            hidden: false,
            isDefault: true,
            supportedReasoningEfforts: [ReasoningEffortOption(reasoningEffort: "medium", description: "")],
            defaultReasoningEffort: "medium",
            inputModalities: ["text"]
        )
    }
#endif
