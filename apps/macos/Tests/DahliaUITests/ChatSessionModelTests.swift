import DahliaFoundation
import DahliaStorage
import Foundation
@testable import Dahlia
@testable import DahliaAI
@testable import DahliaDomain
@testable import DahliaUI

#if canImport(Testing)
    import Testing

    @MainActor
    struct ChatSessionModelTests {
        @Test
        func commandNotificationsRemainVisibleAfterTheTurnCompletes() async {
            let service = TestChatService(mode: .blockBeforeOutput)
            let settings = AppSettings()
            settings.currentWorkspace = Self.testWorkspace()
            let session = ChatSessionController(service: service, settings: settings)
            session.composer.draft = "/mcp"
            session.sendDraft()
            await waitUntil { session.turnControl.activeTurnID != nil }
            await service.yieldBlockedEvent(.notice(message: "dahlia: connected\n12 tools"))
            await waitUntil { session.timeline.messages.contains { $0.role == .notice(.info) } }
            await service.yieldBlockedEvent(.notice(message: "glean: needs sign-in", level: .warning))
            await service.completeBlockedTurn()
            await waitUntil { !session.hasPendingGenerationWork }
            #expect(session.turnControl.noticeMessage == nil)
            #expect(session.timeline.messages.map(\.role) == [.user, .notice(.info), .notice(.warning)])
            #expect(session.timeline.messages.map(\.text) == ["/mcp", "dahlia: connected\n12 tools", "glean: needs sign-in"])

            session.composer.draft = "Next question"
            session.sendDraft()
            await waitUntil { session.turnControl.activeTurnID != nil }
            await service.completeBlockedTurn()
            await waitUntil { !session.hasPendingGenerationWork }
            #expect(session.timeline.messages.filter { $0.role == .notice(.info) }.map(\.text) == ["dahlia: connected\n12 tools"])
            #expect(session.timeline.messages.filter { $0.role == .notice(.warning) }.map(\.text) == ["glean: needs sign-in"])
        }

        @Test(arguments: [true, false])
        func compactionShowsProgressThenItsResultOrNothing(succeeds: Bool) async {
            let service = TestChatService(mode: .blockBeforeOutput)
            let settings = AppSettings()
            settings.currentWorkspace = Self.testWorkspace()
            let session = ChatSessionController(service: service, settings: settings)
            session.composer.draft = "/compact"
            session.sendDraft()
            await waitUntil { session.turnControl.activeTurnID != nil }
            await service.yieldBlockedEvent(.compactionStarted)
            await waitUntil { session.turnControl.isCompacting }
            #expect(session.timeline.messages.map(\.role) == [.user, .compaction(nil), .assistant])
            // The progress row replaces the thinking indicator.
            #expect(!session.turnControl.showsStandaloneThinking)
            let compaction = ChatCompaction(tokensBefore: 43700, tokensAfter: 17200)
            await service.yieldBlockedEvent(.compactionEnded(succeeds ? compaction : nil))
            await waitUntil { !session.turnControl.isCompacting }
            #expect(session.timeline.messages.map(\.role) == [.user] + (succeeds ? [.compaction(compaction)] : []) + [.assistant])
        }

        @Test
        func slashCommandsReachPiBeforeAutomaticContextAndExplicitMeetingReferences() async {
            let service = TestChatService(mode: .complete)
            let settings = AppSettings()
            let workspace = Self.testWorkspace()
            settings.currentWorkspace = workspace
            let context = ChatContext.meeting(id: .v7(), name: "Current meeting", calendarEvent: nil)
            let session = ChatSessionController(
                modelID: "default-model", service: service, settings: settings,
                contextProvider: TestChatContextProvider(context: context)
            )
            let reference = Self.meetingReference(name: "Selected", offset: 0)
            session.updateAvailableMeetings([reference], catalogWorkspaceID: workspace.id)
            session.addMeetingReference(reference)
            session.composer.draft = "/skill:summary compare"
            session.sendDraft()
            await waitUntil { !session.turnControl.isGenerating }
            let expected = "/skill:summary compare meeting:\(TypeID.encode(reference.id, as: .meeting))"
            #expect(await service.sentTextBlocks == [[expected]])
            #expect(session.composer.draft.isEmpty)
            session.retry()
            await waitUntil { !session.turnControl.isGenerating }
            #expect(await service.sentTextBlocks == [[expected], [expected]])
        }

        @Test
        func toolActivityUpdatesDuringAWaitAndClearsAfterCompletionAndStop() async {
            let service = TestChatService(mode: .blockBeforeOutput)
            let settings = AppSettings()
            settings.currentWorkspace = Self.testWorkspace()
            let session = ChatSessionController(service: service, settings: settings)
            for stop in [false, true] {
                session.composer.draft = "Inspect folder"
                session.sendDraft()
                await waitUntil { session.turnControl.activeTurnID != nil }
                #expect(session.turnControl.toolActivity == nil)
                let running = ChatToolActivity(name: "ls", status: .running)
                await service.yieldBlockedEvent(.toolActivity(running))
                await waitUntil { session.turnControl.toolActivity == running }
                #expect(session.turnControl.isGenerating && session.timeline.messages.last?.toolActivities.last == running)

                let denied = ChatToolActivity(name: "ls", status: .inaccessible)
                await service.yieldBlockedEvent(.toolActivity(denied))
                await waitUntil { session.turnControl.toolActivity == denied }
                #expect(session.turnControl.isGenerating && session.timeline.messages.last?.toolActivities == [denied])
                #expect(session.errorMessage == nil)

                if stop {
                    session.stop()
                } else {
                    await service.yieldBlockedEvent(.delta(itemID: "reply", text: "Access is restricted."))
                    await waitUntil { session.turnControl.toolActivity == nil }
                    await service.completeBlockedTurn()
                }
                await waitUntil { !session.hasPendingGenerationWork }
                #expect(session.turnControl.toolActivity == nil)
            }
        }

        @Test
        func newTasksUseAutoReviewAndPreserveExplicitSelections() {
            #expect(ChatSessionController(service: ChatSessionEngine(runtime: PiRuntimeService())).approval.selectedApprovalMethod == .autoReview)
            for method in ChatApprovalMethod.allCases {
                #expect(ChatSessionController(approvalMethod: method, service: ChatSessionEngine(runtime: PiRuntimeService()))
                    .approval.selectedApprovalMethod == method)
            }
        }

        @Test
        func chatHiddenWhenModelsChangedListsThemAgain() async {
            let service = TestChatService(mode: .complete)
            let session = ChatSessionController(service: service)
            await session.prepare()
            let listings = await service.modelListings

            // `modelsDidChange` reaches only shown chats; this one prepares when it shows again.
            service.modelChanges.advance()
            await session.prepare()

            #expect(await service.modelListings == listings + 1)
        }

        @Test
        func approvalMethodSelectionUpdatesAnExistingTask() async {
            let service = TestChatService(mode: .complete)
            let session = ChatSessionController(
                backendThreadID: "thread-1",
                approvalMethod: .ask,
                service: service
            )

            session.selectApprovalMethod(.autoReview)
            session.selectApprovalMethod(.ask)
            session.selectApprovalMethod(.autoReview)
            await waitUntilAsync { await service.approvalMethodUpdates.last == .autoReview }

            #expect(session.approval.selectedApprovalMethod == .autoReview)
            #expect(await service.approvalMethodUpdates == [.autoReview])
        }

        @Test
        func approvalChangeDuringTurnStartIsPersistedAfterTheStartedMethod() async {
            let service = TestChatService(mode: .delayTurnHandleIgnoringCancellation)
            let settings = AppSettings()
            settings.currentWorkspace = Self.testWorkspace()
            let session = ChatSessionController(
                backendThreadID: "thread-1",
                approvalMethod: .ask,
                service: service,
                settings: settings
            )
            session.composer.draft = "Question"
            session.sendDraft()
            await waitUntilAsync { await service.isSendWaiting }

            session.selectApprovalMethod(.autoReview)
            await service.resumeDelayedSend()
            await waitUntilAsync { await service.completedApprovalMethodUpdates.last == .autoReview }

            #expect(await service.turnApprovalMethods == [.ask])
            #expect(session.approval.selectedApprovalMethod == .autoReview)
            session.stop()
            await waitUntil { !session.turnControl.isGenerating }
        }

        @Test
        func autoReviewSelectionIsPersisted() async {
            let service = TestChatService(mode: .complete)
            let session = ChatSessionController(
                backendThreadID: "thread-1",
                approvalMethod: .ask,
                service: service
            )
            session.selectApprovalMethod(.autoReview)
            await waitUntilAsync { await service.completedApprovalMethodUpdates.last == .autoReview }
            #expect(session.approval.selectedApprovalMethod == .autoReview)
        }

        @Test
        func approvalUpdateRetryDoesNotResendThePreviousPrompt() async {
            let service = TestChatService(
                mode: .complete,
                approvalMethodUpdateError: .invalidProtocolResponse
            )
            let settings = AppSettings()
            settings.currentWorkspace = Self.testWorkspace()
            let session = ChatSessionController(
                backendThreadID: "thread-1",
                approvalMethod: .ask,
                service: service,
                settings: settings
            )
            session.composer.draft = "Question"
            session.sendDraft()
            await waitUntil { !session.turnControl.isGenerating }
            session.selectApprovalMethod(.autoReview)
            await waitUntil { session.hasApprovalMethodUpdateFailure }

            session.retry()
            await waitUntilAsync { await service.approvalMethodUpdates.count == 2 }

            #expect(await service.sentTextBlocks == [["Question"]])
        }

        @Test
        func revertingToTheSavedApprovalMethodClearsFailureAndContinuesQueuedInput() async {
            let service = TestChatService(
                mode: .complete,
                approvalMethodUpdateError: .invalidProtocolResponse
            )
            let settings = AppSettings()
            settings.currentWorkspace = Self.testWorkspace()
            let session = ChatSessionController(
                backendThreadID: "thread-1",
                approvalMethod: .ask,
                service: service,
                settings: settings
            )
            session.composer.draft = "Initial question"
            session.sendDraft()
            await waitUntil { !session.turnControl.isGenerating }
            session.selectApprovalMethod(.autoReview)
            await waitUntil { session.hasApprovalMethodUpdateFailure }
            session.enqueueManualInput(ChatManualSubmission(text: "Queued question", images: []))

            session.selectApprovalMethod(.ask)
            await waitUntil { !session.turnControl.isGenerating }

            #expect(!session.hasApprovalMethodUpdateFailure)
            #expect(session.errorMessage == nil)
            #expect(await service.sentTextBlocks == [["Initial question"], ["Queued question"]])
            #expect(await service.approvalMethodUpdates == [.autoReview])
        }

        @Test
        func failedTurnStartKeepsTheApprovalUpdateRetryAvailable() async {
            let service = TestChatService(
                mode: .alwaysFail,
                approvalMethodUpdateError: .invalidProtocolResponse
            )
            let settings = AppSettings()
            settings.currentWorkspace = Self.testWorkspace()
            let session = ChatSessionController(
                backendThreadID: "thread-1",
                approvalMethod: .ask,
                service: service,
                settings: settings
            )
            session.selectApprovalMethod(.autoReview)
            await waitUntil { session.hasApprovalMethodUpdateFailure }

            session.composer.draft = "Question"
            session.sendDraft()
            await waitUntil { !session.turnControl.isGenerating }

            #expect(session.hasApprovalMethodUpdateFailure)
            #expect(await service.sentTextBlocks == [["Question"]])

            session.retry()
            await waitUntilAsync { await service.sentTextBlocks.count == 2 }
            await waitUntil { !session.turnControl.isGenerating }

            #expect(session.hasApprovalMethodUpdateFailure)
            #expect(await service.approvalMethodUpdates == [.autoReview])
        }

        @Test
        func releaseLetsAnAcceptedApprovalUpdateFinish() async {
            let service = TestChatService(
                mode: .complete,
                delaysApprovalMethodUpdate: true
            )
            let session = ChatSessionController(
                backendThreadID: "thread-1",
                approvalMethod: .ask,
                service: service
            )
            session.selectApprovalMethod(.autoReview)
            await waitUntilAsync { await service.isApprovalMethodUpdateWaiting }

            session.release()
            await service.resumeDelayedApprovalMethodUpdate()
            await waitUntilAsync { await service.completedApprovalMethodUpdates == [.autoReview] }
        }

        @Test
        func restoredTaskRestoresItsApprovalMethod() async {
            let service = TestChatService(mode: .complete, restoredApprovalMethod: .autoReview)
            let settings = AppSettings()
            let workspace = Self.testWorkspace()
            settings.currentWorkspace = workspace
            let session = ChatSessionController(
                backendThreadID: "thread-1",
                approvalMethod: .ask,
                service: service,
                settings: settings
            )

            await session.restore()

            #expect(session.approval.selectedApprovalMethod == .autoReview)
        }

        @Test
        func selectionDuringRestoreWinsAndSendingWaitsForRestoredPermissions() async {
            let service = TestChatService(
                mode: .complete,
                delaysLoad: true,
                restoredApprovalMethod: .autoReview
            )
            let settings = AppSettings()
            let workspace = Self.testWorkspace()
            settings.currentWorkspace = workspace
            let session = ChatSessionController(
                backendThreadID: "thread-1",
                approvalMethod: .ask,
                service: service,
                settings: settings
            )
            let restoreTask = Task { await session.restore() }
            await waitUntilAsync { await service.isLoadWaiting }

            session.composer.draft = "Question"
            #expect(session.turnControl.isRestoring)
            #expect(!session.canShowEditableEmptyState)
            #expect(!session.canSend)
            session.sendDraft()
            session.selectApprovalMethod(.ask)

            await service.resumeDelayedLoad()
            await restoreTask.value
            await waitUntilAsync { await service.completedApprovalMethodUpdates.last == .ask }

            #expect(session.approval.selectedApprovalMethod == .ask)
            #expect(await service.sentTextBlocks.isEmpty)
        }

        @Test(arguments: ChatApprovalMethod.allCases)
        func restorePreservesStoredApprovalMethod(method: ChatApprovalMethod) async {
            let service = TestChatService(
                mode: .complete,
                delaysLoad: true,
                restoredApprovalMethod: method
            )
            let settings = AppSettings()
            let workspace = Self.testWorkspace()
            settings.currentWorkspace = workspace
            let session = ChatSessionController(
                backendThreadID: "thread-1",
                service: service,
                settings: settings
            )
            let restoreTask = Task { await session.restore() }
            await waitUntilAsync { await service.isLoadWaiting }

            #expect(session.approval.selectedApprovalMethod == .autoReview)

            await service.resumeDelayedLoad()
            await restoreTask.value

            #expect(session.approval.selectedApprovalMethod == method)
            #expect(await service.completedApprovalMethodUpdates.isEmpty)
        }

        @Test
        func failedRestoreKeepsSendingDisabledUntilRetryRestoresPermissions() async {
            let service = TestChatService(
                mode: .complete,
                restoredApprovalMethod: .autoReview,
                resumeErrors: [.invalidProtocolResponse]
            )
            let settings = AppSettings()
            let workspace = Self.testWorkspace()
            settings.currentWorkspace = workspace
            let session = ChatSessionController(
                backendThreadID: "thread-1",
                service: service,
                settings: settings
            )
            session.composer.draft = "Question"

            await session.restore()

            #expect(session.turnControl.needsRestore)
            #expect(!session.canShowEditableEmptyState)
            #expect(!session.canSend)
            session.sendDraft()
            #expect(await service.sentTextBlocks.isEmpty)
            #expect(await service.approvalMethodUpdates.isEmpty)
            session.selectApprovalMethod(.ask)

            await session.restore()
            await waitUntilAsync { await service.completedApprovalMethodUpdates.last == .ask }

            #expect(!session.turnControl.needsRestore)
            #expect(session.canShowEditableEmptyState)
            #expect(session.approval.selectedApprovalMethod == .ask)
            #expect(session.canSend)
        }

        @Test
        func taskWithoutStoredApprovalMethodRestoresToAutoReview() async {
            let service = TestChatService(mode: .complete)
            let settings = AppSettings()
            let workspace = Self.testWorkspace()
            settings.currentWorkspace = workspace
            let session = ChatSessionController(
                backendThreadID: "thread-1",
                service: service,
                settings: settings
            )

            await session.restore()
            await waitUntilAsync { await service.approvalMethodUpdates.last == .autoReview }

            #expect(session.approval.selectedApprovalMethod == .autoReview)
        }

        @Test
        func composerContentIncludesTextMeetingReferencesAndImages() {
            let session = ChatSessionController(service: ChatSessionEngine(runtime: PiRuntimeService()))

            #expect(!session.composer.hasComposerContent)

            session.composer.draft = "Question"
            #expect(session.composer.hasComposerContent)

            session.composer.draft = ""
            session.composer.selectedMeetingReferenceIDs = [UUID.v7()]
            #expect(session.composer.hasComposerContent)

            session.composer.selectedMeetingReferenceIDs = []
            session.composer.attachedImages = [ChatImageAttachment(data: Data([0x01]), mimeType: "image/png")]
            #expect(session.composer.hasComposerContent)
        }

        @Test
        func telemetryCountsManualPromptsWithoutCountingRetries() async {
            let service = TestChatService(mode: .complete, restoredApprovalMethod: .autoReview)
            let settings = AppSettings()
            settings.currentWorkspace = Self.testWorkspace()
            var events: [UsageTelemetryEvent] = []
            let session = ChatSessionController(
                modelID: "default-model",
                effort: "medium",
                service: service,
                settings: settings,
                usageTelemetryReporter: { events.append($0) }
            )

            await waitUntil { !session.turnControl.isGenerating }
            session.composer.draft = "Question"
            session.sendDraft()
            await waitUntil { !session.turnControl.isGenerating }
            session.retry()
            await waitUntil { !session.turnControl.isGenerating }

            #expect(events == [
                .aiChatPromptSubmitted,
            ])
        }

        @Test
        func firstSendCreatesThreadAndStreamsThenReconcilesRollout() async {
            let service = TestChatService(mode: .complete)
            let settings = AppSettings()
            let oldModel = settings.chatModelID
            let oldEffort = settings.chatReasoningEffort
            settings.currentWorkspace = Self.testWorkspace()
            defer {
                settings.chatModelID = oldModel
                settings.chatReasoningEffort = oldEffort
            }
            let session = ChatSessionController(
                modelID: "default-model",
                effort: "medium",
                service: service,
                settings: settings
            )

            #expect(session.backendThreadID == nil)
            session.composer.draft = "Question"
            session.sendDraft()
            await waitUntil { !session.turnControl.isGenerating }

            #expect(session.backendThreadID == "thread-1")
            #expect(session.timeline.messages.map(\.text) == ["Question", "Final answer"])
            #expect(session.timeline.messages.last?.reasoning == "Considered the question")
            #expect(session.title == "Question" && session.timeline.lastLoadedItemSeq == 3)
            #expect(await service.sentTextBlocks == [["Question"]])
            #expect(await service.turnApprovalMethods == [.autoReview])
            #expect(await service.threadNames == ["Question"])
        }

        @Test
        func missingThreadIsResumedBeforeRetryingFollowUp() async {
            let service = TestChatService(mode: .complete)
            let settings = AppSettings()
            settings.currentWorkspace = Self.testWorkspace()
            let session = ChatSessionController(
                modelID: "default-model",
                effort: "medium",
                approvalMethod: .ask,
                service: service,
                settings: settings
            )

            session.composer.draft = "Question"
            session.sendDraft()
            await waitUntil { !session.turnControl.isGenerating }
            await service.failNextTurn(with: .rpcError(
                code: -32600,
                message: "thread not found: thread-1"
            ))

            session.composer.draft = "Follow up"
            session.sendDraft()
            await waitUntil { !session.turnControl.isGenerating }

            #expect(session.backendThreadID == "thread-1")
            #expect(session.errorMessage == nil)
            #expect(await service.resumedThreadIDs == ["thread-1"])
            #expect(await service.sentTextBlocks == [["Question"], ["Follow up"], ["Follow up"]])
            #expect(await service.turnApprovalMethods == [.ask, .ask, .ask])
            #expect(session.approval.selectedApprovalMethod == .ask)
            #expect(session.timeline.messages.map(\.text) == ["Question", "Final answer", "Follow up", "Final answer"])
        }

        @Test
        func stopWhileTurnHandleIsReturningStopsTheOwnedRuntime() async {
            let service = TestChatService(mode: .delayTurnHandleIgnoringCancellation)
            let settings = AppSettings()
            settings.currentWorkspace = Self.testWorkspace()
            let session = ChatSessionController(
                modelID: "default-model",
                effort: "medium",
                service: service,
                settings: settings
            )
            session.composer.draft = "Question"
            session.sendDraft()
            await waitUntilAsync { await service.isSendWaiting }

            session.stop()
            await service.resumeDelayedSend()
            await waitUntilAsync { await service.interruptCount == 1 }

            #expect(!session.turnControl.isGenerating)
            #expect(session.timeline.messages.isEmpty)
            #expect(session.composer.draft == "Question")
        }

        @Test
        func stopBeforeTurnHandleReturnsWaitsBeforeStartingQueuedInput() async {
            let service = TestChatService(mode: .delayTurnHandleIgnoringCancellation)
            let settings = AppSettings()
            settings.currentWorkspace = Self.testWorkspace()
            let session = ChatSessionController(
                modelID: "default-model",
                effort: "medium",
                service: service,
                settings: settings
            )
            session.composer.draft = "Question"
            session.sendDraft()
            await waitUntilAsync { await service.isSendWaiting }

            session.stop()
            session.composer.draft = "Follow up"
            session.sendDraft()
            await Task.yield()
            await Task.yield()

            #expect(await service.sentTextBlocks == [["Question"]])

            await service.resumeDelayedSend()
            await waitUntilAsync { await service.interruptCount == 1 }
            await waitUntilAsync { await service.sentTextBlocks.count == 2 }

            #expect(await service.sentTextBlocks == [["Question"], ["Follow up"]])

            session.stop()
            await waitUntil { !session.turnControl.isGenerating }
        }

        @Test
        func sendDraftSerializesMultipleMeetingReferencesBeforeInstruction() async {
            let service = TestChatService(mode: .complete)
            let settings = AppSettings()
            let workspace = Self.testWorkspace()
            settings.currentWorkspace = workspace
            let session = ChatSessionController(
                modelID: "default-model",
                effort: "medium",
                service: service,
                settings: settings
            )
            let first = Self.meetingReference(name: "First", offset: -60)
            let second = Self.meetingReference(name: "Second", offset: 0)
            session.updateAvailableMeetings([first, second], catalogWorkspaceID: workspace.id)
            session.addMeetingReference(first)
            session.addMeetingReference(second)
            session.addMeetingReference(first)
            session.composer.draft = "Compare them"

            session.sendDraft()
            await waitUntil { !session.turnControl.isGenerating }

            let expected = "meeting:\(TypeID.encode(first.id, as: .meeting)) "
                + "meeting:\(TypeID.encode(second.id, as: .meeting)) Compare them"
            #expect(await service.sentTextBlocks == [[expected]])
            #expect(session.composer.selectedMeetingReferenceIDs.isEmpty)
            #expect(session.composer.draft.isEmpty)
            #expect(session.composer.displayText(expected) == "First Second Compare them")

            session.retry()
            await waitUntil { !session.turnControl.isGenerating }
            #expect(await service.sentTextBlocks == [[expected], [expected]])
        }

        @Test
        func meetingReferenceCanBeSentWithoutInstruction() async {
            let service = TestChatService(mode: .complete)
            let settings = AppSettings()
            let workspace = Self.testWorkspace()
            settings.currentWorkspace = workspace
            let session = ChatSessionController(
                modelID: "default-model",
                effort: "medium",
                service: service,
                settings: settings
            )
            let meeting = Self.meetingReference(name: "Reference Only", offset: 0)
            session.updateAvailableMeetings([meeting], catalogWorkspaceID: workspace.id)
            session.addMeetingReference(meeting)

            #expect(session.canSend)
            session.sendDraft()
            await waitUntil { !session.turnControl.isGenerating }

            #expect(await service.sentTextBlocks == [["meeting:\(TypeID.encode(meeting.id, as: .meeting))"]])
        }

        @Test
        func meetingCatalogUpdatesNamesAndPrunesDeletedDraftReferences() {
            let settings = AppSettings()
            let workspace = Self.testWorkspace()
            settings.currentWorkspace = workspace
            let session = ChatSessionController(
                service: TestChatService(mode: .complete),
                settings: settings
            )
            let meeting = Self.meetingReference(name: "Original", offset: 0)
            session.updateAvailableMeetings([meeting], catalogWorkspaceID: workspace.id)
            session.addMeetingReference(meeting)
            let renamed = ChatMeetingReference(
                id: meeting.id,
                name: "Renamed",
                recordingStartedAt: meeting.recordingStartedAt
            )
            session.updateAvailableMeetings([renamed], catalogWorkspaceID: workspace.id)

            #expect(session.composer.meetingDisplayName(for: meeting.id) == "Renamed")
            session.updateAvailableMeetings([], catalogWorkspaceID: workspace.id)
            #expect(session.composer.selectedMeetingReferenceIDs.isEmpty)
            #expect(session.composer.meetingDisplayName(for: meeting.id) == "Renamed")
        }

        @Test
        func anotherWorkspaceCatalogDoesNotPruneDetachedSessionReferences() {
            let settings = AppSettings()
            let workspace = Self.testWorkspace()
            settings.currentWorkspace = workspace
            let session = ChatSessionController(
                service: TestChatService(mode: .complete),
                settings: settings
            )
            let meeting = Self.meetingReference(name: "Original", offset: 0)
            session.updateAvailableMeetings([meeting], catalogWorkspaceID: workspace.id)
            session.addMeetingReference(meeting)

            let otherWorkspace = Self.testWorkspace()
            session.updateAvailableMeetings([], catalogWorkspaceID: otherWorkspace.id)

            #expect(session.composer.selectedMeetingReferenceIDs == [meeting.id])
            #expect(session.composer.meetingDisplayName(for: meeting.id) == "Original")

            session.updateAvailableMeetings([], catalogWorkspaceID: workspace.id)
            #expect(session.composer.selectedMeetingReferenceIDs.isEmpty)
        }

        @Test
        func loadingSameWorkspaceCatalogDoesNotPruneReferences() {
            let settings = AppSettings()
            let workspace = Self.testWorkspace()
            settings.currentWorkspace = workspace
            let session = ChatSessionController(
                service: TestChatService(mode: .complete),
                settings: settings
            )
            let meeting = Self.meetingReference(name: "Original", offset: 0)
            session.updateAvailableMeetings([meeting], catalogWorkspaceID: workspace.id)
            session.addMeetingReference(meeting)

            session.updateAvailableMeetings(
                [],
                catalogWorkspaceID: workspace.id,
                isCatalogLoaded: false
            )
            #expect(session.composer.selectedMeetingReferenceIDs == [meeting.id])

            session.updateAvailableMeetings([meeting], catalogWorkspaceID: workspace.id)
            #expect(session.composer.selectedMeetingReferenceIDs == [meeting.id])
        }

        @Test
        func missingWorkspaceCatalogDoesNotPruneReferences() {
            let settings = AppSettings()
            settings.currentWorkspace = nil
            let session = ChatSessionController(
                service: TestChatService(mode: .complete),
                settings: settings
            )
            let reference = ChatMeetingReference(id: .v7(), name: "Cached", recordingStartedAt: .now)
            session.addMeetingReference(reference)

            session.updateAvailableMeetings([], catalogWorkspaceID: nil)

            #expect(session.composer.selectedMeetingReferenceIDs == [reference.id])
        }

        @Test(arguments: [false, true])
        func restoredRawReferencesUseCachedNamesAcrossTitleAndMessages(legacy: Bool) {
            let settings = AppSettings()
            let workspace = Self.testWorkspace()
            settings.currentWorkspace = workspace
            let meeting = Self.meetingReference(name: "Weekly Sync", offset: 0)
            let token = "meeting:\(legacy ? meeting.id.uuidString : TypeID.encode(meeting.id, as: .meeting))"
            let session = ChatSessionController(
                title: "\(token) Review",
                messages: [ChatMessage(role: .user, text: "Use (\(token)).")],
                service: TestChatService(mode: .complete),
                settings: settings
            )

            session.updateAvailableMeetings([meeting], catalogWorkspaceID: workspace.id)

            #expect(session.displayTitle == "Weekly Sync Review")
            #expect(session.composer.displayText(session.timeline.messages[0].text) == "Use (Weekly Sync).")
        }

        @Test
        func stopKeepsPartialResponse() async {
            let service = TestChatService(mode: .block)
            let settings = AppSettings()
            settings.currentWorkspace = Self.testWorkspace()
            let session = ChatSessionController(
                modelID: "default-model",
                effort: "medium",
                service: service,
                settings: settings
            )
            session.composer.draft = "Question"
            session.sendDraft()
            await waitUntil { session.timeline.messages.last?.text == "Partial" }

            session.stop()
            await waitUntil { !session.turnControl.isGenerating }
            await waitUntilAsync { await service.interruptCount == 1 }

            #expect(session.timeline.messages.last?.text == "Partial")
            #expect(session.timeline.messages.last?.isStreaming == false)
            #expect(await service.interruptCount == 1)
        }

        @Test
        func approvalRequestIsPresentedAndDecisionIsForwarded() async {
            let service = TestChatService(mode: .block)
            let settings = AppSettings()
            settings.currentWorkspace = Self.testWorkspace()
            let session = ChatSessionController(
                modelID: "default-model",
                effort: "medium",
                service: service,
                settings: settings
            )
            session.composer.draft = "Question"
            session.sendDraft()
            await waitUntil { session.timeline.messages.last?.text == "Partial" }

            let request = ChatApprovalRequest(
                id: "s:approval-1",
                kind: .commandExecution,
                command: "ls -la"
            )
            await service.yieldBlockedEvent(.approvalRequested(request))
            await waitUntil { session.approval.pendingApproval == request }

            session.respondToApproval(id: request.id, decision: .accept)
            await waitUntilAsync { await service.approvalDecisions.count == 1 }

            #expect(session.approval.pendingApproval == request)
            #expect(session.approval.respondingApprovalID == request.id)
            #expect(await service.approvalDecisions == [
                TestChatService.ApprovalDecision(id: "s:approval-1", decision: .accept),
            ])
            await service.yieldBlockedEvent(.approvalResolved(id: request.id))
            await waitUntil { session.approval.pendingApproval == nil }
            #expect(session.approval.respondingApprovalID == nil)
        }

        @Test
        func approvalDecisionOutsidePresentedActionsIsIgnored() async {
            let service = TestChatService(mode: .block)
            let settings = AppSettings()
            settings.currentWorkspace = Self.testWorkspace()
            let session = ChatSessionController(
                modelID: "default-model",
                effort: "medium",
                service: service,
                settings: settings
            )
            session.composer.draft = "Question"
            session.sendDraft()
            await waitUntil { session.timeline.messages.last?.text == "Partial" }

            let request = ChatApprovalRequest(
                id: "s:mcp-approval",
                kind: .mcpToolCall,
                mcpServer: "dahlia",
                mcpTool: "update_project",
                mcpArguments: "{}"
            )
            await service.yieldBlockedEvent(.approvalRequested(request))
            await waitUntil { session.approval.pendingApproval == request }

            session.respondToApproval(id: request.id, decision: .acceptForSession)
            try? await Task.sleep(for: .milliseconds(20))

            #expect(await service.approvalDecisions.isEmpty)
            #expect(session.approval.respondingApprovalID == nil)
            session.stop()
            await waitUntil { !session.turnControl.isGenerating }
        }

        @Test
        func decidingOneApprovalDoesNotResolveAnotherPendingRequest() async {
            let service = TestChatService(mode: .block)
            let settings = AppSettings()
            settings.currentWorkspace = Self.testWorkspace()
            let session = ChatSessionController(
                modelID: "default-model",
                effort: "medium",
                service: service,
                settings: settings
            )
            session.composer.draft = "Question"
            session.sendDraft()
            await waitUntil { session.timeline.messages.last?.text == "Partial" }

            let first = ChatApprovalRequest(
                id: "s:approval-a",
                kind: .commandExecution,
                command: "date"
            )
            let second = ChatApprovalRequest(
                id: "s:approval-b",
                kind: .commandExecution,
                command: "uname -s"
            )
            await service.yieldBlockedEvent(.approvalRequested(first))
            await service.yieldBlockedEvent(.approvalRequested(second))
            await waitUntil { session.approval.pendingApprovals.count == 2 }

            session.respondToApproval(id: first.id, decision: .accept)
            await waitUntilAsync { await service.approvalDecisions.count == 1 }

            #expect(session.approval.pendingApprovals == [first, second])
            #expect(await service.approvalDecisions == [
                TestChatService.ApprovalDecision(id: first.id, decision: .accept),
            ])
            await service.yieldBlockedEvent(.approvalResolved(id: first.id))
            await waitUntil { session.approval.pendingApprovals == [second] }
            session.respondToApproval(id: second.id, decision: .accept)
            #expect(await service.approvalDecisions == [
                TestChatService.ApprovalDecision(id: first.id, decision: .accept),
            ])
            await waitUntil { session.canDecidePendingApproval }
            session.respondToApproval(id: second.id, decision: .accept)
            await waitUntilAsync { await service.approvalDecisions.count == 2 }
            session.stop()
            await waitUntil { !session.turnControl.isGenerating }
        }

        @Test
        func staleApprovalDecisionAdvancesToTheNextRequest() async {
            let service = TestChatService(mode: .block)
            let settings = AppSettings()
            settings.currentWorkspace = Self.testWorkspace()
            let session = ChatSessionController(
                modelID: "default-model",
                effort: "medium",
                service: service,
                settings: settings
            )
            session.composer.draft = "Question"
            session.sendDraft()
            await waitUntil { session.timeline.messages.last?.text == "Partial" }

            let first = ChatApprovalRequest(id: "s:first", kind: .commandExecution, command: "date")
            let second = ChatApprovalRequest(id: "s:second", kind: .commandExecution, command: "uname")
            await service.yieldBlockedEvent(.approvalRequested(first))
            await service.yieldBlockedEvent(.approvalRequested(second))
            await waitUntil { session.approval.pendingApprovals == [first, second] }
            await service.expireApproval(id: first.id)

            session.respondToApproval(id: first.id, decision: .accept)
            await waitUntil { session.approval.pendingApprovals == [second] }
            #expect(session.approval.respondingApprovalID == nil)
            await waitUntil { session.canDecidePendingApproval }

            session.stop()
            await waitUntil { !session.turnControl.isGenerating }
        }

        @Test
        func stopCancelsAllApprovalsBeforeInterrupting() async {
            let service = TestChatService(mode: .block)
            let settings = AppSettings()
            settings.currentWorkspace = Self.testWorkspace()
            let session = ChatSessionController(
                modelID: "default-model",
                effort: "medium",
                service: service,
                settings: settings
            )
            session.composer.draft = "Question"
            session.sendDraft()
            await waitUntil { session.timeline.messages.last?.text == "Partial" }

            await service.yieldBlockedEvent(.approvalRequested(ChatApprovalRequest(
                id: "s:approval-1",
                kind: .fileChange
            )))
            await service.yieldBlockedEvent(.approvalRequested(ChatApprovalRequest(
                id: "s:approval-2",
                kind: .commandExecution
            )))
            await waitUntil { session.approval.pendingApprovals.count == 2 }

            session.stop()
            await waitUntil { !session.turnControl.isGenerating }
            await waitUntilAsync { await service.lifecycleEvents.count == 3 }

            #expect(session.approval.pendingApproval == nil)
            #expect(await service.approvalDecisions == [
                TestChatService.ApprovalDecision(id: "s:approval-1", decision: .cancel),
                TestChatService.ApprovalDecision(id: "s:approval-2", decision: .cancel),
            ])
            #expect(await service.lifecycleEvents == [
                .approval("s:approval-1", .cancel),
                .approval("s:approval-2", .cancel),
                .interrupt,
            ])
        }

        @Test
        func staleRolloutDoesNotReplaceCompletedStream() async {
            let service = TestChatService(mode: .staleRollout)
            let settings = AppSettings()
            settings.currentWorkspace = Self.testWorkspace()
            let session = ChatSessionController(
                modelID: "default-model",
                effort: "medium",
                service: service,
                settings: settings
            )

            session.composer.draft = "Question"
            session.sendDraft()
            await waitUntil { !session.turnControl.isGenerating }

            #expect(session.timeline.messages.map(\.text) == ["Question", "Final answer"])
        }

        @Test
        func rolloutWithoutReasoningPreservesStreamedSummary() async {
            let service = TestChatService(mode: .rolloutWithoutReasoning)
            let settings = AppSettings()
            settings.currentWorkspace = Self.testWorkspace()
            let session = ChatSessionController(
                modelID: "default-model",
                effort: "medium",
                service: service,
                settings: settings
            )

            session.composer.draft = "Question"
            session.sendDraft()
            await waitUntil { !session.turnControl.isGenerating }

            #expect(session.timeline.messages.last?.text == "Final answer")
            #expect(session.timeline.messages.last?.reasoning == "Considered the question")
        }

        @Test
        func multipleAgentMessageItemsSeparateTheFinalAnswerFromEarlierSteps() async {
            let service = TestChatService(mode: .multipleMessages)
            let settings = AppSettings()
            settings.currentWorkspace = Self.testWorkspace()
            let session = ChatSessionController(
                modelID: "default-model",
                effort: "medium",
                service: service,
                settings: settings
            )

            session.composer.draft = "Question"
            session.sendDraft()
            await waitUntil { !session.turnControl.isGenerating }

            #expect(session.timeline.messages.map(\.text) == ["Question", "First answer", "Second answer"])
            #expect(session.timeline.messages.allSatisfy { !$0.isStreaming })
        }

        @Test
        func explicitlyStoppedReleasedSessionInterruptsAndUnsubscribes() async {
            let service = TestChatService(mode: .block)
            let settings = AppSettings()
            settings.currentWorkspace = Self.testWorkspace()
            let session = ChatSessionController(
                modelID: "default-model",
                effort: "medium",
                service: service,
                settings: settings
            )
            session.composer.draft = "Question"
            session.sendDraft()
            await waitUntil { session.turnControl.activeTurnID != nil }

            session.release(stoppingRun: true)
            await waitUntil { !session.turnControl.isGenerating }
            await waitUntilAsync { await service.interruptCount == 1 }
            await waitUntilAsync { await service.unsubscribeCount == 1 }

            #expect(await service.unsubscribedThreadIDs == ["thread-1"])
        }

        @Test(arguments: [false, true])
        func releasingViewKeepsAcceptedRunAlive(delaysHandle: Bool) async {
            let service = TestChatService(mode: delaysHandle ? .delayTurnHandleIgnoringCancellation : .block)
            let settings = AppSettings()
            settings.currentWorkspace = Self.testWorkspace()
            let session = ChatSessionController(service: service, settings: settings)
            session.composer.draft = "Question"
            session.sendDraft()
            if delaysHandle {
                await waitUntilAsync { await service.isSendWaiting }
            } else {
                await waitUntil { session.turnControl.activeTurnID != nil }
            }

            session.release()
            if delaysHandle { await service.resumeDelayedSend() }
            await waitUntil { !session.turnControl.isGenerating }
            await waitUntilAsync { await service.unsubscribeCount == 1 }

            #expect(await service.interruptCount == 0)
            await service.completeBlockedTurn()
        }

        @Test
        func threadReferenceCanBeSentAloneAndRemovedWithoutLosingNewSelections() async {
            let service = TestChatService(mode: .complete)
            let settings = AppSettings()
            settings.currentWorkspace = Self.testWorkspace()
            let session = ChatSessionController(service: service, settings: settings)
            let target = ChatThreadSummary(id: "selected-thread", title: "Research", updatedAt: .now)
            session.addThreadReference(target)
            session.addThreadReference(target)
            #expect(session.composer.selectedThreadReferences.count == 1)
            #expect(session.canSend)
            session.sendDraft()
            await waitUntil { !session.turnControl.isGenerating }
            #expect(await service.sentTextBlocks == [["thread:selected-thread"]])
            #expect(session.composer.selectedThreadReferences.isEmpty)

            session.addThreadReference(target)
            session.composer.draft = "/help"
            #expect(session.composer.serializedComposerText == "/help thread:selected-thread")
            let snapshot = ChatComposerSnapshot(draft: "/help", referenceIDs: [], images: [], threadReferences: [target])
            session.addThreadReference(ChatThreadSummary(id: "new-selection", title: "New", updatedAt: .now))
            session.composer.clearComposer(ifMatching: snapshot)
            #expect(session.composer.selectedThreadReferences.count == 2)
            session.composer.selectedThreadReferences = []
            #expect(!session.composer.hasComposerContent)
        }

        @Test
        func everyTurnUsesLatestContextWithoutExposingPromptMarkup() async throws {
            let service = TestChatService(mode: .staleRollout)
            let settings = AppSettings()
            let workspace = Self.testWorkspace()
            settings.currentWorkspace = workspace
            let firstContext = try ChatContext.meeting(
                id: #require(UUID(uuidString: "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA")),
                name: "First",
                calendarEvent: nil
            )
            let secondContext = try ChatContext.meeting(
                id: #require(UUID(uuidString: "BBBBBBBB-BBBB-BBBB-BBBB-BBBBBBBBBBBB")),
                name: "Second",
                calendarEvent: nil
            )
            let contextProvider = TestChatContextProvider(context: firstContext)
            let session = ChatSessionController(
                modelID: "default-model",
                effort: "medium",
                service: service,
                settings: settings,
                contextProvider: contextProvider
            )

            session.composer.draft = "First question"
            session.sendDraft()
            await waitUntil { !session.turnControl.isGenerating }
            contextProvider.context = secondContext
            session.composer.draft = "Second question"
            session.sendDraft()
            await waitUntil { !session.turnControl.isGenerating }

            #expect(await service.sentTextBlocks == [
                ChatPromptCodec.encodeTextBlocks(text: "First question", context: firstContext),
                ChatPromptCodec.encodeTextBlocks(text: "Second question", context: secondContext),
            ])
            #expect(session.timeline.messages.filter { $0.role == .user }.map(\.text) == [
                "First question", "Second question",
            ])
            #expect(session.timeline.messages.filter { $0.role == .user }.map(\.context) == [
                firstContext, secondContext,
            ])
            #expect(await service.threadNames == ["First question"])
        }

        @Test
        func contextFailureKeepsDraftAndDoesNotSend() async {
            let service = TestChatService(mode: .complete)
            let settings = AppSettings()
            settings.currentWorkspace = Self.testWorkspace()
            let contextProvider = TestChatContextProvider(
                error: PiRuntimeError.invalidProtocolResponse
            )
            let session = ChatSessionController(
                modelID: "default-model",
                effort: "medium",
                service: service,
                settings: settings,
                contextProvider: contextProvider
            )
            session.composer.draft = "Keep this"

            session.sendDraft()
            await waitUntil { !session.turnControl.isGenerating }

            #expect(session.composer.draft == "Keep this")
            #expect(!session.turnControl.isPreparingTurn)
            #expect(session.timeline.messages.isEmpty)
            #expect(session.errorMessage != nil)
            #expect(session.turnControl.lastSubmittedText == "Keep this")
            #expect(await service.sentTextBlocks.isEmpty)
        }

        @Test
        func contextFailureReplacesStaleRetryAndSuccessfulRetryClearsDraft() async {
            let service = TestChatService(mode: .staleRollout)
            let settings = AppSettings()
            settings.currentWorkspace = Self.testWorkspace()
            let contextProvider = TestChatContextProvider()
            let session = ChatSessionController(
                modelID: "default-model",
                effort: "medium",
                service: service,
                settings: settings,
                contextProvider: contextProvider
            )
            session.composer.draft = "Previous question"
            session.sendDraft()
            await waitUntil { !session.turnControl.isGenerating }

            contextProvider.error = PiRuntimeError.invalidProtocolResponse
            session.composer.draft = "Current question"
            session.sendDraft()
            await waitUntil { !session.turnControl.isGenerating }

            #expect(session.turnControl.lastSubmittedText == "Current question")
            #expect(session.composer.draft == "Current question")
            #expect(await service.sentTextBlocks == [["Previous question"]])

            contextProvider.error = nil
            session.retry()
            await waitUntil { !session.turnControl.isGenerating }

            #expect(session.composer.draft.isEmpty)
            #expect(await service.sentTextBlocks == [["Previous question"], ["Current question"]])
        }

        @Test
        func unavailableSelectedMeetingKeepsDraftAndDoesNotSend() async {
            let service = TestChatService(mode: .complete)
            let settings = AppSettings()
            let workspace = Self.testWorkspace()
            settings.currentWorkspace = workspace
            let contextProvider = ChatContextProvider()
            contextProvider.update(
                workspaceID: workspace.id,
                meetingID: UUID.v7(),
                draftMeeting: nil,
                dbQueue: nil
            )
            let session = ChatSessionController(
                modelID: "default-model",
                effort: "medium",
                service: service,
                settings: settings,
                contextProvider: contextProvider
            )
            session.composer.draft = "Keep selected meeting question"

            session.sendDraft()
            await waitUntil { !session.turnControl.isGenerating }

            #expect(session.composer.draft == "Keep selected meeting question")
            #expect(session.timeline.messages.isEmpty)
            #expect(session.errorMessage == L10n.chatSelectedMeetingUnavailable)
            #expect(await service.sentTextBlocks.isEmpty)
        }

        private static func testWorkspace() -> WorkspaceRecord {
            WorkspaceRecord(
                id: .v7(),
                path: "/tmp/chat-test-workspace",
                name: "Chat Test",
                createdAt: .now,
                lastOpenedAt: .now
            )
        }

        private static func meetingReference(name: String, offset: TimeInterval) -> ChatMeetingReference {
            ChatMeetingReference(
                id: .v7(),
                name: name,
                recordingStartedAt: .now.addingTimeInterval(offset)
            )
        }

        private func waitUntil(
            _ predicate: @MainActor () -> Bool
        ) async {
            if await pollUntil({ predicate() }) { return }
            Issue.record("Timed out waiting for chat state")
        }

        private func waitUntilAsync(
            _ predicate: @escaping @Sendable () async -> Bool
        ) async {
            if await pollUntil({ await predicate() }) { return }
            Issue.record("Timed out waiting for asynchronous chat state")
        }

    }

    extension ChatSessionModelTests {}

    actor TestChatService: ChatServicing {
        nonisolated let modelChanges = RevisionSignal()
        struct ApprovalDecision: Equatable {
            let id: String
            let decision: ChatApprovalDecision
        }

        enum Mode {
            case complete
            case readerOverflow
            case block
            case blockBeforeOutput
            case burstThenBlock
            case bufferedBurstThenInterrupt
            case finishesWithoutTerminal
            case interruptedThenBlock
            case failThenComplete
            case alwaysFail
            case staleRollout
            case rolloutWithoutReasoning
            case multipleMessages
            case delayFirstSendIgnoringCancellation
            case delayTurnHandleIgnoringCancellation
        }

        let mode: Mode
        private let commitsFreshSessionBeforeFailure: Bool
        private let delaysFreshSessionStart: Bool
        private let availableCommands: [ChatSlashCommand]
        private let delaysLoad: Bool
        private let respectsLoadCancellation: Bool
        private let returnsEmptyHistory: Bool
        private let delaysModels: Bool
        private var modelErrors: [PiRuntimeError]
        private var delayedModelsContinuations: [CheckedContinuation<Void, Never>] = []
        private var modelsReleased = false
        var modelsWaitingCount: Int { delayedModelsContinuations.count }

        func resumeDelayedModels() {
            modelsReleased = true
            let waiting = delayedModelsContinuations
            delayedModelsContinuations.removeAll()
            for continuation in waiting {
                continuation.resume()
            }
        }

        private let earlierPages: [String: ChatMessagePage]
        private let initialEarlierCursor: String?
        private let delaysEarlierMessages: Bool
        private var delayedEarlierContinuation: CheckedContinuation<Void, Never>?
        private(set) var earlierRequests: [String] = []
        private var earlierErrors: [PiRuntimeError] = []

        func failNextEarlierLoad() { earlierErrors.append(.invalidProtocolResponse) }

        var isEarlierWaiting: Bool { delayedEarlierContinuation != nil }

        func completeEarlierLoad() {
            delayedEarlierContinuation?.resume()
            delayedEarlierContinuation = nil
        }

        func loadEarlierMessages(threadID _: String, cursor: String) async throws -> ChatMessagePage {
            earlierRequests.append(cursor)
            if delaysEarlierMessages {
                await withCheckedContinuation { delayedEarlierContinuation = $0 }
            }
            if !earlierErrors.isEmpty { throw earlierErrors.removeFirst() }
            guard let page = earlierPages[cursor] else { throw PiRuntimeError.invalidProtocolResponse }
            return page
        }

        private let restoredApprovalMethod: ChatApprovalMethod?
        private let restoredReadOnly: Bool
        private let approvalMethodUpdateError: PiRuntimeError?
        private let delaysApprovalMethodUpdate: Bool
        private var resumeErrors: [PiRuntimeError]
        private var steerErrors: [PiRuntimeError]
        private(set) var sentTextBlocks: [[String]] = []
        private(set) var steeredTextBlocks: [[String]] = []
        private(set) var threadNames: [String] = []
        private(set) var interruptCount = 0
        private(set) var approvalDecisions: [ApprovalDecision] = []
        private(set) var lifecycleEvents: [LifecycleEvent] = []
        private(set) var unsubscribedThreadIDs: [String] = []
        private(set) var resumedThreadIDs: [String] = []
        private(set) var acquiredThreadLeaseCount = 0
        private(set) var approvalMethodUpdates: [ChatApprovalMethod] = []
        private(set) var completedApprovalMethodUpdates: [ChatApprovalMethod] = []
        private(set) var turnApprovalMethods: [ChatApprovalMethod] = []
        private(set) var freshSessionStarts: [Bool] = []
        private(set) var returnedSendCount = 0
        private var turnErrors: [PiRuntimeError] = []
        private var blockedContinuation: AsyncThrowingStream<ChatTurnEvent, any Error>.Continuation?
        private var delayedSendContinuation: CheckedContinuation<Void, Never>?
        private var delayedLoadContinuation: CheckedContinuation<Void, Never>?
        private var isLoadReleased = false
        private var delayedApprovalMethodUpdateContinuation: CheckedContinuation<Void, any Error>?
        private var activeLocalTurnID: UUID?
        private var pendingApprovalIDs: [String] = []

        var unsubscribeCount: Int {
            unsubscribedThreadIDs.count
        }

        var isSendWaiting: Bool {
            delayedSendContinuation != nil
        }

        var isLoadWaiting: Bool {
            delayedLoadContinuation != nil
        }

        var isApprovalMethodUpdateWaiting: Bool {
            delayedApprovalMethodUpdateContinuation != nil
        }

        init(
            mode: Mode,
            commitsFreshSessionBeforeFailure: Bool = false,
            delaysFreshSessionStart: Bool = false,
            commands: [ChatSlashCommand] = [],
            steerErrors: [PiRuntimeError] = [],
            delaysLoad: Bool = false,
            respectsLoadCancellation: Bool = false,
            returnsEmptyHistory: Bool = false,
            delaysModels: Bool = false,
            modelErrors: [PiRuntimeError] = [],
            restoredApprovalMethod: ChatApprovalMethod? = nil,
            restoredReadOnly: Bool = false,
            approvalMethodUpdateError: PiRuntimeError? = nil,
            delaysApprovalMethodUpdate: Bool = false,
            resumeErrors: [PiRuntimeError] = [],
            earlierPages: [String: ChatMessagePage] = [:],
            initialEarlierCursor: String? = nil,
            delaysEarlierMessages: Bool = false
        ) {
            self.mode = mode
            self.commitsFreshSessionBeforeFailure = commitsFreshSessionBeforeFailure
            self.delaysFreshSessionStart = delaysFreshSessionStart
            self.availableCommands = commands
            self.steerErrors = steerErrors
            self.delaysLoad = delaysLoad
            self.respectsLoadCancellation = respectsLoadCancellation
            self.returnsEmptyHistory = returnsEmptyHistory
            self.delaysModels = delaysModels
            self.modelErrors = modelErrors
            self.restoredApprovalMethod = restoredApprovalMethod
            self.restoredReadOnly = restoredReadOnly
            self.approvalMethodUpdateError = approvalMethodUpdateError
            self.delaysApprovalMethodUpdate = delaysApprovalMethodUpdate
            self.resumeErrors = resumeErrors
            self.earlierPages = earlierPages
            self.initialEarlierCursor = initialEarlierCursor
            self.delaysEarlierMessages = delaysEarlierMessages
        }

        private var attachments: [ChatTurnHandle] = []

        func setAttachment(_ handle: ChatTurnHandle) { attachments.append(handle) }

        func addLiveAttachment(isReadOnly: Bool = false) {
            let id = UUID.v7()
            if isReadOnly { activeLocalTurnID = id }
            let (stream, reader) = AsyncThrowingStream<ChatTurnEvent, any Error>.makeStream()
            blockedContinuation = reader
            reader.yield(.started(turnID: "live"))
            attachments.append(ChatTurnHandle(
                id: id, events: stream,
                snapshot: ChatThread(
                    id: "thread-1",
                    title: "Question",
                    messages: [ChatMessage(role: .assistant, text: "Saved partial")],
                    model: nil,
                    reasoningEffort: nil,
                    isReadOnly: isReadOnly
                )
            ))
        }

        func attach(threadID _: String) async throws -> ChatTurnHandle? {
            attachments.isEmpty ? nil : attachments.removeFirst()
        }

        private(set) var modelListings = 0

        func commands(threadID _: String?) async throws -> [ChatSlashCommand] { availableCommands }

        func models(forceRefresh _: Bool) async throws -> [AIModel] {
            modelListings += 1
            if delaysModels, !modelsReleased {
                await withCheckedContinuation { delayedModelsContinuations.append($0) }
            }
            if !modelErrors.isEmpty { throw modelErrors.removeFirst() }
            return [Self.model]
        }

        func listThreads(cursor _: String?) async throws -> ChatThreadPage {
            ChatThreadPage(threads: [], nextCursor: nil)
        }

        func loadThread(id: String) async throws -> ChatThread {
            if delaysLoad, !isLoadReleased {
                await withCheckedContinuation { continuation in
                    delayedLoadContinuation = continuation
                }
            }
            if respectsLoadCancellation { try Task.checkCancellation() }
            let assistantMessages: [ChatMessage] = switch mode {
            case .complete, .readerOverflow, .block, .blockBeforeOutput, .burstThenBlock, .bufferedBurstThenInterrupt,
                 .finishesWithoutTerminal, .interruptedThenBlock, .failThenComplete, .alwaysFail,
                 .delayFirstSendIgnoringCancellation, .delayTurnHandleIgnoringCancellation:
                [ChatMessage(
                    id: "history-assistant-\(sentTextBlocks.count)", role: .assistant, text: "Final answer", reasoning: "Considered the question"
                )]
            case .rolloutWithoutReasoning:
                [ChatMessage(id: "history-assistant-\(sentTextBlocks.count)", role: .assistant, text: "Final answer")]
            case .staleRollout, .multipleMessages:
                []
            }
            let decoded = ChatPromptCodec.decodeTextBlocks(sentTextBlocks.last ?? ["Question"])
            let userMessages: [ChatMessage] = decoded.text.nilIfBlank.map { text in
                [ChatMessage(id: "history-user-\(sentTextBlocks.count)", role: .user, text: text, context: decoded.context)]
            } ?? []
            return ChatThread(
                id: id,
                title: "Question",
                messages: returnsEmptyHistory ? [] : userMessages + assistantMessages,
                model: nil,
                reasoningEffort: nil, isReadOnly: restoredReadOnly, lastItemSeq: Int64(1 + sentTextBlocks.count * 2)
            )
        }

        func resumeThread(id: String) async throws -> ChatThread {
            resumedThreadIDs.append(id)
            if !resumeErrors.isEmpty {
                throw resumeErrors.removeFirst()
            }
            let thread = try await loadThread(id: id)
            return ChatThread(
                id: thread.id,
                title: thread.title,
                messages: thread.messages,
                model: thread.model,
                reasoningEffort: thread.reasoningEffort,
                approvalMethod: restoredApprovalMethod,
                earlierMessagesCursor: initialEarlierCursor, isReadOnly: thread.isReadOnly, lastItemSeq: thread.lastItemSeq
            )
        }

        func startThread(model _: String?, effort: String) async throws -> ChatThread {
            ChatThread(
                id: "thread-1",
                title: "",
                messages: [],
                model: "default-model",
                reasoningEffort: effort
            )
        }

        func acquireThreadLease(threadID _: String) async -> UUID {
            acquiredThreadLeaseCount += 1
            return UUID.v7()
        }

        func setThreadName(threadID _: String, name: String) async {
            threadNames.append(name)
        }

        func send(
            threadID _: String,
            inputs: [AgentInput],
            model _: String?,
            effort _: String
        ) async throws -> AsyncThrowingStream<ChatTurnEvent, any Error> {
            let textBlocks = inputs.compactMap(\.textValue)
            sentTextBlocks.append(textBlocks)
            if mode == .delayFirstSendIgnoringCancellation, sentTextBlocks.count == 1 {
                await withCheckedContinuation { continuation in
                    delayedSendContinuation = continuation
                }
            }
            returnedSendCount += 1
            if !turnErrors.isEmpty {
                let error = turnErrors.removeFirst()
                return AsyncThrowingStream { continuation in
                    continuation.finish(throwing: error)
                }
            }
            if mode == .failThenComplete, sentTextBlocks.count == 1 {
                throw PiRuntimeError.invalidProtocolResponse
            }
            if mode == .alwaysFail {
                throw PiRuntimeError.invalidProtocolResponse
            }
            let (stream, continuation) = AsyncThrowingStream<ChatTurnEvent, any Error>.makeStream()
            continuation.yield(.started(turnID: "turn-1"))
            switch mode {
            case .readerOverflow:
                return Self.overflowStream()
            case .complete, .staleRollout, .rolloutWithoutReasoning, .failThenComplete, .alwaysFail,
                 .delayFirstSendIgnoringCancellation:
                continuation.yield(.reasoningDelta(
                    itemID: "reasoning-1",
                    summaryIndex: 0,
                    text: "Considered the question"
                ))
                continuation.yield(.reasoningCompleted(itemID: "reasoning-1", text: "Considered the question"))
                continuation.yield(.delta(itemID: "item-1", text: "Final "))
                continuation.yield(.completed(itemID: "item-1", text: "Final answer"))
                continuation.yield(.completed(itemID: nil, text: nil))
                continuation.finish()
            case .block:
                continuation.yield(.delta(itemID: "item-1", text: "Partial"))
                blockedContinuation = continuation
            case .blockBeforeOutput:
                blockedContinuation = continuation
            case .delayTurnHandleIgnoringCancellation:
                blockedContinuation = continuation
            case .burstThenBlock:
                continuation.yield(.delta(itemID: "item-1", text: "First"))
                continuation.yield(.delta(itemID: "item-1", text: " second"))
                blockedContinuation = continuation
            case .bufferedBurstThenInterrupt:
                for _ in 0 ..< 2048 {
                    continuation.yield(.delta(itemID: "item-1", text: "x"))
                }
                continuation.yield(.interrupted)
                continuation.finish()
            case .finishesWithoutTerminal:
                continuation.yield(.delta(itemID: "item-1", text: "Partial answer"))
                continuation.finish()
            case .interruptedThenBlock:
                continuation.yield(.delta(itemID: "item-1", text: "Partial answer"))
                continuation.yield(.interrupted)
                blockedContinuation = continuation
            case .multipleMessages:
                continuation.yield(.delta(itemID: "item-1", text: "First "))
                continuation.yield(.completed(itemID: "item-1", text: "First answer"))
                continuation.yield(.delta(itemID: "item-2", text: "Second "))
                continuation.yield(.completed(itemID: "item-2", text: "Second answer"))
                continuation.yield(.completed(itemID: nil, text: nil))
                continuation.finish()
            }
            return stream
        }

        func beginTurn(
            threadID: String,
            inputs: [AgentInput],
            model: String?,
            effort: String,
            approvalMethod: ChatApprovalMethod,
            startsFreshSession: Bool
        ) async throws -> ChatTurnHandle {
            turnApprovalMethods.append(approvalMethod)
            freshSessionStarts.append(startsFreshSession)
            let stream: AsyncThrowingStream<ChatTurnEvent, any Error>
            do {
                if startsFreshSession, delaysFreshSessionStart, freshSessionStarts.filter(\.self).count == 1 {
                    await withCheckedContinuation { delayedSendContinuation = $0 }
                    try Task.checkCancellation()
                }
                stream = try await send(
                    threadID: threadID,
                    inputs: inputs,
                    model: model,
                    effort: effort
                )
            } catch {
                if startsFreshSession, commitsFreshSessionBeforeFailure {
                    throw ChatFreshSessionCommittedError(underlyingError: error)
                }
                throw error
            }
            let id = UUID.v7()
            activeLocalTurnID = id
            if mode == .delayTurnHandleIgnoringCancellation, returnedSendCount == 1 {
                await withCheckedContinuation { continuation in
                    delayedSendContinuation = continuation
                }
            }
            return ChatTurnHandle(id: id, events: stream, approvalMethod: approvalMethod)
        }

        func updateApprovalMethod(
            threadID _: String,
            approvalMethod: ChatApprovalMethod
        ) async throws -> ChatApprovalMethod {
            approvalMethodUpdates.append(approvalMethod)
            if delaysApprovalMethodUpdate {
                try Task.checkCancellation()
                try await withTaskCancellationHandler {
                    try await withCheckedThrowingContinuation { continuation in
                        delayedApprovalMethodUpdateContinuation = continuation
                    }
                } onCancel: {
                    Task { await self.cancelDelayedApprovalMethodUpdate() }
                }
            }
            if let approvalMethodUpdateError {
                throw approvalMethodUpdateError
            }
            completedApprovalMethodUpdates.append(approvalMethod)
            return approvalMethod
        }

        func failNextTurn(with error: PiRuntimeError) {
            turnErrors.append(error)
        }

        func decideApproval(turnID: UUID, id: String, decision: ChatApprovalDecision) async throws {
            guard turnID == activeLocalTurnID, pendingApprovalIDs.contains(id) else {
                throw PiRuntimeError.approvalNoLongerPending
            }
            pendingApprovalIDs.removeAll { $0 == id }
            await respondToApproval(id: id, decision: decision)
        }

        func stopTurn(_ turnID: UUID) async {
            guard turnID == activeLocalTurnID else { return }
            for approvalID in pendingApprovalIDs {
                await respondToApproval(id: approvalID, decision: .cancel)
            }
            pendingApprovalIDs.removeAll()
            await interrupt(threadID: "thread-1", turnID: "turn-1")
            activeLocalTurnID = nil
        }

        func interrupt(threadID _: String, turnID _: String) async {
            interruptCount += 1
            lifecycleEvents.append(.interrupt)
            blockedContinuation?.yield(.interrupted)
            blockedContinuation?.finish()
            blockedContinuation = nil
        }

        func respondToApproval(id: String, decision: ChatApprovalDecision) async {
            approvalDecisions.append(ApprovalDecision(id: id, decision: decision))
            lifecycleEvents.append(.approval(id, decision))
        }

        enum LifecycleEvent: Equatable {
            case approval(String, ChatApprovalDecision)
            case interrupt
        }

        func steer(threadID _: String, turnID _: String, inputs: [AgentInput]) async throws {
            let textBlocks = inputs.compactMap(\.textValue)
            steeredTextBlocks.append(textBlocks)
            if !steerErrors.isEmpty {
                throw steerErrors.removeFirst()
            }
        }

        func completeBlockedTurn(with event: ChatTurnEvent = .completed(itemID: nil, text: nil)) {
            blockedContinuation?.yield(event)
            blockedContinuation?.finish()
            blockedContinuation = nil
        }

        func yieldBlockedEvent(_ event: ChatTurnEvent) {
            if case let .approvalRequested(request) = event {
                pendingApprovalIDs.append(request.id)
            }
            blockedContinuation?.yield(event)
        }

        func expireApproval(id: String) {
            pendingApprovalIDs.removeAll { $0 == id }
        }

        func resumeDelayedSend() {
            delayedSendContinuation?.resume()
            delayedSendContinuation = nil
        }

        func resumeDelayedLoad() {
            isLoadReleased = true
            delayedLoadContinuation?.resume()
            delayedLoadContinuation = nil
        }

        func resumeDelayedApprovalMethodUpdate() {
            delayedApprovalMethodUpdateContinuation?.resume()
            delayedApprovalMethodUpdateContinuation = nil
        }

        private func cancelDelayedApprovalMethodUpdate() {
            delayedApprovalMethodUpdateContinuation?.resume(throwing: CancellationError())
            delayedApprovalMethodUpdateContinuation = nil
        }

        func unsubscribe(threadID: String) async {
            unsubscribedThreadIDs.append(threadID)
        }

        private static let model = AIModel(
            id: "default",
            model: "default-model",
            displayName: "Default",
            description: "",
            hidden: false,
            isDefault: true,
            supportedReasoningEfforts: [
                ReasoningEffortOption(reasoningEffort: "medium", description: ""),
            ],
            defaultReasoningEffort: "medium",
            inputModalities: ["text"]
        )
    }

#endif
