import DahliaFoundation
import DahliaStorage
import Foundation
@testable import Dahlia
@testable import DahliaDomain
@testable import DahliaUI

#if canImport(Testing)
    import DahliaAI
    import Testing

    @MainActor
    struct ChatSteeringTests {

        @Test(arguments: ["/mcp", "/skill:summary compare"])
        func slashCommandsStayPendingInsteadOfEnteringTheSteeringRPC(command: String) {
            let session = makeSession(service: TestChatService(mode: .block))
            let commandInput = ChatManualSubmission(text: command, images: [])
            let followUp = ChatManualSubmission(text: "Follow-up", images: [])
            session.turnControl.pendingManualInputs = [commandInput, followUp]

            #expect(session.nextPendingSteerInput() == nil)
            #expect(session.turnControl.pendingManualInputs == [commandInput, followUp])
        }

        @Test(arguments: [false, true])
        func queuedCommandRunsAfterTheActiveTurnAndKeepsLaterInputInOrder(stopActiveTurn: Bool) async {
            let service = TestChatService(mode: .blockBeforeOutput)
            let session = makeSession(service: service)
            session.composer.draft = "First question"
            session.sendDraft()
            await waitUntil { session.turnControl.activeTurnID != nil }

            session.composer.draft = "/mcp"
            session.sendDraft()
            #expect(session.pendingCommand?.text == "/mcp")
            session.composer.draft = "Later question"
            session.sendDraft()
            #expect(session.turnControl.pendingManualInputs.map(\.text) == ["/mcp", "Later question"])
            #expect(await service.steeredTextBlocks.isEmpty)

            if stopActiveTurn {
                session.stop()
                await waitUntil { !session.turnControl.isGenerating && !session.turnControl.isTurnCleanupPending }
                #expect(session.turnControl.isQueuePaused)
                #expect(session.turnControl.pendingManualInputs.map(\.text) == ["/mcp", "Later question"])
                session.resumeQueue()
            } else {
                await service.completeBlockedTurn()
            }
            await waitUntilAsync { await service.sentTextBlocks.count == 2 }
            await waitUntil { session.turnControl.activeTurnID != nil }
            #expect(await service.sentTextBlocks == [["First question"], ["/mcp"]])
            #expect(session.turnControl.pendingManualInputs.map(\.text) == ["Later question"])
            #expect(await service.steeredTextBlocks.isEmpty)
            await service.yieldBlockedEvent(.notice(message: "dahlia: connected"))
            await service.completeBlockedTurn()

            await waitUntilAsync { await service.sentTextBlocks.count == 3 }
            await waitUntil { session.turnControl.activeTurnID != nil }
            #expect(await service.sentTextBlocks == [["First question"], ["/mcp"], ["Later question"]])
            #expect(session.pendingCommand == nil)
            await service.completeBlockedTurn()
            await waitUntil { !session.hasPendingGenerationWork }
            #expect(session.timeline.messages.filter { $0.role == .notice(.info) }.map(\.text) == ["dahlia: connected"])
            #expect(session.errorMessage == nil)
        }

        @Test
        func cancellingAQueuedCommandAllowsTheFollowingInputToSteer() async throws {
            let service = TestChatService(mode: .block)
            let session = makeSession(service: service)
            session.composer.draft = "First question"
            session.sendDraft()
            await waitUntil { session.turnControl.activeTurnID != nil }
            session.composer.draft = "/mcp"
            session.sendDraft()
            let command = try #require(session.pendingCommand)
            session.composer.draft = "Follow-up"
            session.sendDraft()
            session.cancelPendingCommand(command)

            await waitUntilAsync { await service.steeredTextBlocks.count == 1 }
            #expect(session.pendingCommand == nil)
            #expect(await service.steeredTextBlocks == [["Follow-up"]])
            #expect(await service.sentTextBlocks == [["First question"]])
            session.stop()
            await waitUntil { !session.hasPendingGenerationWork }
        }

        @Test
        func releasingTheSessionDiscardsAQueuedCommand() async {
            let service = TestChatService(mode: .blockBeforeOutput)
            let session = makeSession(service: service)
            session.composer.draft = "First question"
            session.sendDraft()
            await waitUntil { session.turnControl.activeTurnID != nil }
            session.composer.draft = "/mcp"
            session.sendDraft()
            #expect(session.pendingCommand != nil)
            session.release()
            await waitUntil { !session.hasPendingGenerationWork }
            #expect(session.turnControl.pendingManualInputs.isEmpty)
            #expect(await service.sentTextBlocks == [["First question"]])
            #expect(await service.steeredTextBlocks.isEmpty)
        }

        @Test
        func manualInputSteersTheActiveTurnWithoutStoppingItsResponse() async {
            let service = TestChatService(mode: .block)
            let session = makeSession(service: service)

            session.composer.draft = "First question"
            session.sendDraft()
            await waitUntil { session.turnControl.activeTurnID != nil }

            session.composer.draft = "Follow-up while responding"
            #expect(session.canSend)
            session.sendDraft()
            await waitUntilAsync { await service.steeredTextBlocks.count == 1 }
            await waitUntil { session.timeline.messages.count { $0.role == .user } == 2 }

            #expect(session.timeline.messages.filter { $0.role == .user }.map(\.isSteer) == [false, true])
            #expect(session.turnControl.isGenerating)
            #expect(session.composer.draft.isEmpty)
            #expect(session.timeline.messages.filter { $0.role == .user }.map(\.text) == [
                "First question",
                "Follow-up while responding",
            ])
            #expect(await service.steeredTextBlocks == [["Follow-up while responding"]])
            session.stop()
            await waitUntil { !session.turnControl.isGenerating }
            #expect(!session.turnControl.showsStandaloneThinking)
        }

        @Test
        func queuedInputsWaitForCompletionAndRunInOrder() async {
            let service = TestChatService(mode: .blockBeforeOutput)
            let session = makeSession(service: service)
            session.composer.draft = "Start"
            session.sendDraft()
            await waitUntil { session.turnControl.activeTurnID != nil }
            for text in ["Next", "Last"] {
                session.composer.draft = text
                session.sendDraft(mode: .queue)
                #expect(session.composer.draft.isEmpty)
            }
            #expect(session.turnControl.pendingManualInputs.map(\.text) == ["Next", "Last"])
            #expect(await service.steeredTextBlocks.isEmpty)
            session.composer.draft = "Next"
            await service.completeBlockedTurn()
            await waitUntilAsync { await service.sentTextBlocks.count == 2 }
            await waitUntil { session.turnControl.activeTurnID != nil }
            #expect(session.composer.draft == "Next")
            #expect(session.turnControl.pendingManualInputs.map(\.text) == ["Last"])
            await service.completeBlockedTurn()
            await waitUntilAsync { await service.sentTextBlocks.count == 3 }
            await waitUntil { session.turnControl.activeTurnID != nil }
            #expect(await service.sentTextBlocks == [["Start"], ["Next"], ["Last"]])
            await service.completeBlockedTurn()
            await waitUntil { !session.hasPendingGenerationWork }
        }

        @Test
        func sendNowPromotesOnlyTheSelectedQueuedMessageAndPreservesDraft() async throws {
            let service = TestChatService(mode: .blockBeforeOutput)
            let session = makeSession(service: service)
            session.composer.draft = "Start"
            session.sendDraft()
            await waitUntil { session.turnControl.activeTurnID != nil }
            for text in ["First", "Second"] {
                session.composer.draft = text
                session.sendDraft(mode: .queue)
            }
            let second = try #require(session.turnControl.pendingManualInputs.last)
            session.composer.draft = "Second"
            session.sendPendingInputNow(id: second.id)
            await waitUntilAsync { await service.steeredTextBlocks.count == 1 }
            #expect(await service.steeredTextBlocks == [["Second"]])
            #expect(session.composer.draft == "Second")
            #expect(session.turnControl.pendingManualInputs.map(\.text) == ["First"])
            session.stop()
            await waitUntil { !session.hasPendingGenerationWork }
            #expect(session.turnControl.isQueuePaused)
            #expect(session.turnControl.pendingManualInputs.map(\.text) == ["First"])
            try session.removePendingInput(id: #require(session.turnControl.pendingManualInputs.first).id)
            #expect(session.turnControl.pendingManualInputs.isEmpty)
        }

        @Test(arguments: [false, true])
        func explicitRecoveryAfterFailurePreservesAndDrainsTheQueue(retries: Bool) async throws {
            let service = TestChatService(mode: .blockBeforeOutput)
            let session = makeSession(service: service, deliveryMode: .queue)
            session.composer.draft = "Start"
            session.sendDraft()
            try #require(await pollUntil { session.turnControl.activeTurnID != nil })
            session.composer.draft = "Queued"
            session.sendDraft(mode: .queue)
            await service.completeBlockedTurn(with: .failed(message: "Connection lost"))
            try #require(await pollUntil {
                !session.turnControl.isGenerating && !session.turnControl.isTurnCleanupPending && session.errorMessage != nil
            })
            #expect(session.turnControl.pendingManualInputs.map(\.text) == ["Queued"])
            if retries {
                session.retry()
            } else {
                session.composer.draft = "Recover"
                session.sendDraft()
            }
            try #require(await pollUntil { await service.sentTextBlocks.count == 2 })
            try #require(await pollUntil { session.turnControl.activeTurnID != nil })
            #expect(session.errorMessage == nil)
            #expect(session.turnControl.pendingManualInputs.map(\.text) == ["Queued"])
            await service.completeBlockedTurn()
            try #require(await pollUntil { await service.sentTextBlocks.count == 3 })
            try #require(await pollUntil { session.turnControl.activeTurnID != nil })
            #expect(await service.sentTextBlocks == [["Start"], [retries ? "Start" : "Recover"], ["Queued"]])
            await service.completeBlockedTurn()
            try #require(await pollUntil { !session.hasPendingGenerationWork })
        }

        @Test
        func editingHoldsTheQueueAndPreservesReferencesAndComposer() async throws {
            let service = TestChatService(mode: .blockBeforeOutput)
            let session = makeSession(service: service)
            session.composer.draft = "Start"
            session.sendDraft()
            await waitUntil { session.turnControl.activeTurnID != nil }
            let meetingID = UUID.v7()
            session.composer.selectedMeetingReferenceIDs = [meetingID]
            session.composer.draft = "Original"
            session.sendDraft(mode: .queue)
            let queued = try #require(session.turnControl.pendingManualInputs.first)
            session.beginEditingPendingInput(id: queued.id)
            session.composer.draft = "Unrelated draft"
            await service.completeBlockedTurn()
            await waitUntil { !session.turnControl.isGenerating }
            #expect(await service.sentTextBlocks.count == 1)
            session.savePendingInput(id: queued.id, draft: "Edited", images: [])
            await waitUntilAsync { await service.sentTextBlocks.count == 2 }
            await waitUntil { session.turnControl.activeTurnID != nil }
            #expect(session.composer.draft == "Unrelated draft")
            let sent = try #require(await service.sentTextBlocks.last?.last)
            #expect(sent.contains("Edited"))
            #expect(sent.contains(ChatMeetingReference.serializedText(referenceIDs: [meetingID], draft: "")))
            await service.completeBlockedTurn()
            await waitUntil { !session.hasPendingGenerationWork }
        }

        @Test
        func pendingEditStateLivesWithTheSessionAndClearsOnCompletion() {
            let session = makeSession(service: TestChatService(mode: .block))
            session.turnControl.isQueuePaused = true
            session.composer.draft = "Independent draft"
            let image = ChatImageAttachment(data: Data([1]), mimeType: "image/png")
            let input = ChatManualSubmission(deliveryMode: .queue, text: "Original", images: [image])
            session.turnControl.pendingManualInputs = [input]
            session.beginEditingPendingInput(id: input.id)
            #expect(session.composer.pendingInputEditDraft == "Original")
            #expect(session.composer.pendingInputEditImages == [image])
            session.composer.pendingInputEditDraft = "Unsaved edit"
            session.beginEditingPendingInput(id: input.id)
            #expect(session.composer.pendingInputEditDraft == "Unsaved edit")
            #expect(session.composer.pendingInputEditImages == [image])
            session.savePendingInput(id: input.id, draft: session.composer.pendingInputEditDraft, images: session.composer.pendingInputEditImages)
            #expect(session.turnControl.pendingManualInputs.first?.text == "Unsaved edit")
            #expect(session.turnControl.pendingManualInputs.first?.images == [image])
            #expect(session.composer.pendingInputEditDraft.isEmpty)
            #expect(session.composer.pendingInputEditImages.isEmpty)
            session.beginEditingPendingInput(id: input.id)
            session.composer.pendingInputEditDraft = "Cancelled edit"
            session.cancelEditingPendingInput()
            #expect(session.composer.pendingInputEditDraft.isEmpty)
            #expect(session.composer.pendingInputEditImages.isEmpty)
            session.beginEditingPendingInput(id: input.id)
            #expect(session.composer.pendingInputEditDraft == "Unsaved edit")
            session.removePendingInput(id: input.id)
            #expect(session.composer.editingPendingInputID == nil)
            #expect(session.composer.pendingInputEditDraft.isEmpty)
            #expect(session.composer.pendingInputEditImages.isEmpty)
            #expect(session.composer.draft == "Independent draft")
        }

        @Test
        func stoppingAnAcceptedQueuedTurnDoesNotRequeueIt() async throws {
            let service = TestChatService(mode: .blockBeforeOutput)
            let session = makeSession(service: service)
            session.composer.draft = "Start"
            session.sendDraft()
            try #require(await pollUntil { session.turnControl.activeTurnID != nil })
            session.composer.draft = "Next"
            session.sendDraft(mode: .queue)
            await service.completeBlockedTurn()
            try #require(await pollUntil { await service.sentTextBlocks.count == 2 })
            try #require(await pollUntil { session.turnControl.activeTurnID != nil })
            session.stop()
            try #require(await pollUntil { !session.turnControl.isGenerating && !session.turnControl.isTurnCleanupPending })
            #expect(session.turnControl.pendingManualInputs.isEmpty)
        }

        @Test
        func cancelledEditLeavesQueueUnchangedAndStaleActionsCannotResurrectIt() {
            let session = makeSession(service: TestChatService(mode: .block))
            session.turnControl.isQueuePaused = true
            let original = ChatManualSubmission(deliveryMode: .queue, text: "Original", images: [])
            session.turnControl.pendingManualInputs = [original]
            session.beginEditingPendingInput(id: original.id)
            session.cancelEditingPendingInput()
            #expect(session.turnControl.pendingManualInputs == [original])
            session.beginEditingPendingInput(id: original.id)
            session.removePendingInput(id: original.id)
            session.savePendingInput(id: original.id, draft: "Stale", images: [])
            session.sendPendingInputNow(id: original.id)
            #expect(session.turnControl.pendingManualInputs.isEmpty)
            #expect(session.composer.editingPendingInputID == nil)
        }

        @Test
        func savingQueuedImageEditsPreservesThreadReferencesAndIdentity() throws {
            let session = makeSession(service: TestChatService(mode: .block))
            session.turnControl.isQueuePaused = true
            let image = ChatImageAttachment(data: Data([1]), mimeType: "image/png")
            let snapshot = ChatComposerSnapshot(
                draft: "Original",
                referenceIDs: [],
                images: [image],
                threadReferences: [ChatThreadSummary(id: "other-thread", title: "Other", updatedAt: .now)]
            )
            let original = ChatManualSubmission(
                deliveryMode: .queue,
                text: "thread:other-thread Original",
                images: [image],
                composerSnapshot: snapshot
            )
            session.turnControl.pendingManualInputs = [original]
            session.beginEditingPendingInput(id: original.id)
            session.savePendingInput(id: original.id, draft: "Edited", images: [image])
            let saved = try #require(session.turnControl.pendingManualInputs.first)
            #expect(saved.id == original.id)
            #expect(saved.images == [image])
            #expect(saved.text == "thread:other-thread Edited")
            #expect(saved.deliveryMode == .queue)
            session.beginEditingPendingInput(id: original.id)
            session.savePendingInput(id: original.id, draft: "Edited again", images: [])
            #expect(session.turnControl.pendingManualInputs.first?.images.isEmpty == true)
            #expect(session.turnControl.isQueuePaused)
        }

        @Test
        func editingAPendingSteerPreservesAnIndependentIdenticalDraft() async throws {
            let service = TestChatService(mode: .blockBeforeOutput)
            let session = makeSession(service: service)
            session.composer.draft = "/mcp"
            session.sendDraft()
            await waitUntil { session.turnControl.activeTurnID != nil }
            session.composer.draft = "Original"
            session.sendDraft()
            let queued = try #require(session.turnControl.pendingManualInputs.first)
            session.beginEditingPendingInput(id: queued.id)
            session.composer.draft = "Edited"
            session.savePendingInput(id: queued.id, draft: "Edited", images: [])
            await service.completeBlockedTurn()
            await waitUntilAsync { await service.sentTextBlocks.count == 2 }
            await waitUntil { session.turnControl.activeTurnID != nil }
            #expect(session.composer.draft == "Edited")
            #expect(await service.sentTextBlocks == [["/mcp"], ["Edited"]])
            await service.completeBlockedTurn()
            await waitUntil { !session.hasPendingGenerationWork }
        }

        @Test
        func newChatsQueueByDefaultAndSwitchingToSteerUsesADifferentSendIcon() async {
            let service = TestChatService(mode: .blockBeforeOutput)
            let session = makeSession(service: service, deliveryMode: nil)
            #expect(session.deliveryMode == .queue)
            let queueIcon = session.deliveryMode.symbol
            session.composer.draft = "Start"
            session.sendDraft()
            await waitUntil { session.turnControl.activeTurnID != nil }
            session.composer.draft = "Queued by default"
            session.sendDraft()
            #expect(session.turnControl.pendingManualInputs.map(\.text) == ["Queued by default"])
            #expect(session.composer.draft.isEmpty)
            #expect(await service.steeredTextBlocks.isEmpty)
            session.deliveryMode = .steer
            #expect(session.deliveryMode.symbol != queueIcon)
            session.composer.draft = "Steer after switching"
            session.sendDraft()
            await waitUntilAsync { await service.steeredTextBlocks.count == 1 }
            #expect(await service.steeredTextBlocks == [["Steer after switching"]])
            #expect(session.turnControl.pendingManualInputs.map(\.text) == ["Queued by default"])
            session.stop()
            await waitUntil { !session.hasPendingGenerationWork }
        }

        private func makeSession(service: TestChatService, deliveryMode: ChatDeliveryMode? = .steer) -> ChatSessionController {
            let settings = TestChatFixtures.appSettings()
            settings.currentWorkspace = WorkspaceRecord(
                id: .v7(),
                path: "/tmp/chat-steering-test-workspace",
                name: "Chat Steering Test",
                createdAt: .now,
                lastOpenedAt: .now
            )
            let session = ChatSessionController(
                modelID: "default-model",
                effort: "medium",
                service: service,
                settings: settings
            )
            if let deliveryMode { session.deliveryMode = deliveryMode }
            return session
        }

        private func waitUntil(_ predicate: @MainActor () -> Bool) async {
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
#endif
