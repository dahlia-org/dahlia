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
    struct ChatThinkingPresentationTests {
        @Test(arguments: [false, true], [false, true])
        func thinkingStartsSynchronouslyAndRemainsVisibleDuringPreparation(stop: Bool, existingThread: Bool) async throws {
            let service = TestChatService(mode: .delayTurnHandleIgnoringCancellation)
            let settings = AppSettings()
            settings.currentWorkspace = Self.testWorkspace()
            let session = ChatSessionController(
                backendThreadID: existingThread ? "existing-thread" : nil,
                messages: existingThread ? [ChatMessage(role: .assistant, text: "Previous response")] : [],
                service: service,
                settings: settings
            )
            session.composer.draft = "Question"

            #expect(!session.turnControl.showsStandaloneThinking)
            session.sendDraft()
            // The welcome screen must disappear before context lookup or Pi startup can suspend.
            let submittedMessage = try #require(session.timeline.conversationMessages.last)
            #expect(submittedMessage.role == .user)
            #expect(submittedMessage.text == "Question")
            #expect(submittedMessage.timestamp != nil)
            #expect(session.turnControl.showsStandaloneThinking)
            #expect(session.composer.draft.isEmpty)

            await waitUntilAsync { await service.isSendWaiting }
            #expect(session.turnControl.isPreparingTurn)
            #expect(session.turnControl.showsStandaloneThinking)
            #expect(session.composer.draft.isEmpty)
            #expect(session.timeline.conversationMessages.last == submittedMessage)

            if stop { session.stop() }
            await service.resumeDelayedSend()
            if !stop {
                await waitUntil { session.turnControl.activeTurnID != nil }
                #expect(!session.turnControl.isPreparingTurn)
                #expect(session.turnControl.showsStandaloneThinking)
                #expect(session.timeline.conversationMessages.filter { $0.role == .user }.map(\.id) == [submittedMessage.id])
                #expect(session.timeline.messages.first { $0.id == submittedMessage.id }?.timestamp == submittedMessage.timestamp)
                #expect(session.timeline.messages.last?.timestamp != nil)
                await service.completeBlockedTurn()
            }
            await waitUntil { !session.hasPendingGenerationWork }
            #expect(!session.turnControl.showsStandaloneThinking)
            #expect(session.composer.draft == (stop ? "Question" : ""))
            #expect(session.timeline.preparingUserMessage == nil)
            #expect(session.timeline.conversationMessages == session.timeline.messages)
            if stop {
                #expect(!session.timeline.conversationMessages.contains { $0.role == .user })
            }
        }

        @Test
        func failedPreparationRemovesPreviewAndRetryShowsOneMessage() async throws {
            let service = TestChatService(mode: .complete)
            let settings = TestChatFixtures.appSettings()
            settings.currentWorkspace = Self.testWorkspace()
            let contextProvider = TestChatContextProvider(error: .invalidProtocolResponse, shouldBlock: true)
            let session = ChatSessionController(service: service, settings: settings, contextProvider: contextProvider)
            session.composer.draft = "Question"

            session.sendDraft()
            #expect(session.timeline.conversationMessages.map(\.text) == ["Question"])
            #expect(session.composer.draft.isEmpty)
            try #require(await pollUntil { contextProvider.requestCount == 1 })
            contextProvider.resume()
            try #require(await pollUntil { !session.turnControl.isGenerating })
            #expect(session.errorMessage != nil)
            #expect(session.timeline.conversationMessages.isEmpty)
            #expect(session.composer.draft == "Question")

            contextProvider.error = nil
            session.retry()
            #expect(session.timeline.conversationMessages.map(\.text) == ["Question"])
            try #require(await pollUntil { !session.hasPendingGenerationWork })
            #expect(session.timeline.conversationMessages.filter { $0.role == .user }.map(\.text) == ["Question"])
            #expect(session.composer.draft.isEmpty)
        }

        @Test(arguments: [false, true], ["", "Question", "Next question"])
        func preparationPreservesComposerRecoveryAndNewDrafts(fails: Bool, nextDraft: String) async throws {
            let service = TestChatService(mode: .complete)
            let settings = TestChatFixtures.appSettings()
            settings.currentWorkspace = Self.testWorkspace()
            let contextProvider = TestChatContextProvider(
                error: fails ? .invalidProtocolResponse : nil,
                shouldBlock: true
            )
            let session = ChatSessionController(service: service, settings: settings, contextProvider: contextProvider)
            let reference = ChatThreadSummary(id: "reference", title: "Reference", updatedAt: .now)
            let meetingID = UUID.v7()
            session.composer.draft = "Question"
            session.composer.selectedMeetingReferenceIDs = [meetingID]
            session.composer.selectedThreadReferences = [reference]

            session.sendDraft()
            #expect(session.composer.draft.isEmpty)
            #expect(session.composer.selectedMeetingReferenceIDs.isEmpty)
            #expect(session.composer.selectedThreadReferences.isEmpty)
            try #require(await pollUntil { contextProvider.requestCount == 1 })
            session.composer.draft = nextDraft
            contextProvider.resume()
            try #require(await pollUntil { !session.hasPendingGenerationWork })

            let restoresComposer = fails && nextDraft.isEmpty
            #expect(session.composer.draft == (restoresComposer ? "Question" : nextDraft))
            #expect(session.composer.selectedMeetingReferenceIDs == (restoresComposer ? [meetingID] : []))
            #expect(session.composer.selectedThreadReferences == (restoresComposer ? [reference] : []))
        }

        @Test
        func failedDeferredSteerRestoresItsOriginalThreadReference() async throws {
            let service = TestChatService(mode: .blockBeforeOutput)
            let settings = TestChatFixtures.appSettings()
            settings.currentWorkspace = Self.testWorkspace()
            let contextProvider = TestChatContextProvider(error: .invalidProtocolResponse, shouldBlock: true)
            let session = ChatSessionController(service: service, settings: settings, contextProvider: contextProvider)
            session.composer.draft = "/mcp"
            session.sendDraft()
            try #require(await pollUntil { session.turnControl.activeTurnID != nil })

            let reference = ChatThreadSummary(id: "reference", title: "Reference", updatedAt: .now)
            session.composer.draft = "Question"
            session.composer.selectedThreadReferences = [reference]
            session.sendDraft(mode: .steer)
            let queued = try #require(session.turnControl.pendingManualInputs.first)
            session.composer.draft = ""
            session.composer.selectedThreadReferences = []

            await service.completeBlockedTurn()
            try #require(await pollUntil { contextProvider.requestCount == 1 })
            contextProvider.resume()
            try #require(await pollUntil { !session.hasPendingGenerationWork })

            #expect(session.errorMessage != nil)
            #expect(session.composer.draft == "Question")
            #expect(session.composer.selectedThreadReferences == [reference])
            #expect(session.composer.serializedComposerText == queued.text)
        }

        @Test(arguments: [false, true])
        func pendingImagePreparationPreventsRestoringThePreviousComposer(stop: Bool) async throws {
            let service = ImageChatService(supportsImages: true)
            let settings = TestChatFixtures.appSettings()
            settings.currentWorkspace = Self.testWorkspace()
            let contextProvider = TestChatContextProvider(error: .invalidProtocolResponse, shouldBlock: true)
            let session = ChatSessionController(
                modelID: "default-model",
                effort: "medium",
                service: service,
                settings: settings,
                contextProvider: contextProvider
            )
            await session.prepare()
            session.composer.draft = "Previous question"
            session.composer.attachedImages = (0 ..< ChatSessionController.maximumAttachedImages).map { _ in
                ChatImageAttachment(data: Data([1]), mimeType: "image/png")
            }
            try #require(session.canSend)
            session.sendDraft()
            try #require(await pollUntil { contextProvider.requestCount == 1 })

            // Model the interval after image import accepts the next image and before decoding completes.
            session.composer.pendingImagePreparationCount = 1
            if stop { session.stop() }
            contextProvider.resume()
            try #require(await pollUntil { !session.hasPendingGenerationWork })
            #expect(session.composer.draft.isEmpty)
            #expect(session.composer.attachedImages.isEmpty)

            session.composer.attachedImages.append(ChatImageAttachment(data: Data([2]), mimeType: "image/png"))
            session.composer.pendingImagePreparationCount = 0
            #expect(session.composer.attachedImages.count == 1)
            #expect(session.canSend)
        }

        @Test
        func standaloneThinkingHandsOffToActiveResponse() async {
            let service = TestChatService(mode: .blockBeforeOutput)
            let settings = AppSettings()
            settings.currentWorkspace = Self.testWorkspace()
            let contextProvider = TestChatContextProvider(shouldBlock: true)
            let session = ChatSessionController(
                modelID: "default-model",
                effort: "medium",
                service: service,
                settings: settings,
                contextProvider: contextProvider
            )
            session.composer.draft = "Question"

            session.sendDraft()
            #expect(session.turnControl.showsStandaloneThinking)
            await waitUntil { contextProvider.requestCount == 1 }
            #expect(session.turnControl.isPreparingTurn)
            #expect(session.timeline.messages.isEmpty)
            #expect(session.turnControl.showsStandaloneThinking)
            #expect(ChatConversationItem.build(
                from: session.timeline.conversationMessages,
                showsStandaloneThinking: session.turnControl.showsStandaloneThinking
            ).count == 2)
            #expect(session.timeline.conversationMessages.last?.text == "Question")

            contextProvider.resume()
            await waitUntil { session.turnControl.activeTurnID != nil }
            #expect(!session.turnControl.isPreparingTurn)
            #expect(session.turnControl.showsStandaloneThinking)
            let waitingItems = ChatConversationItem.build(
                from: session.timeline.messages,
                showsStandaloneThinking: session.turnControl.showsStandaloneThinking
            )
            #expect(waitingItems.count == 2)
            if case let .message(message) = waitingItems.first {
                #expect(message.role == .user)
                #expect(message.text == "Question")
            } else {
                Issue.record("Expected the user message before the thinking indicator")
            }
            #expect(waitingItems.last == .thinking)

            await service.yieldBlockedEvent(.delta(itemID: "item-1", text: "Partial"))
            await waitUntil { session.timeline.messages.last?.text == "Partial" }
            #expect(!session.turnControl.showsStandaloneThinking)

            await service.yieldBlockedEvent(.completed(itemID: "item-1", text: "Partial"))
            await waitUntil { session.turnControl.showsStandaloneThinking }
            #expect(session.timeline.messages.last?.text == "Partial")
            #expect(session.timeline.messages.last?.isStreaming == true)

            await service.yieldBlockedEvent(.reasoningDelta(
                itemID: "reasoning-1",
                summaryIndex: 0,
                text: "More reasoning"
            ))
            await waitUntil { !session.turnControl.showsStandaloneThinking }
            #expect(session.timeline.messages.last?.reasoning == "More reasoning")
            let reasoningItems = ChatConversationItem.build(
                from: session.timeline.messages,
                showsStandaloneThinking: session.turnControl.showsStandaloneThinking
            )
            #expect(!reasoningItems.contains(.thinking))
            if case .message = reasoningItems.last {
                #expect(!reasoningItems.contains(.thinking))
            } else {
                Issue.record("Expected the active response message")
            }

            await service.yieldBlockedEvent(.reasoningCompleted(itemID: "reasoning-1", text: "More reasoning"))
            await waitUntil { session.turnControl.showsStandaloneThinking }

            await service.yieldBlockedEvent(.delta(itemID: "item-2", text: "Next"))
            await waitUntil { !session.turnControl.showsStandaloneThinking }
            #expect(session.timeline.messages.last?.text == "Partial\n\nNext")

            session.stop()
            await waitUntil { !session.turnControl.isGenerating }
            #expect(!session.turnControl.showsStandaloneThinking)
        }

        @Test(arguments: [ChatDeliveryMode.steer, .queue])
        func repeatedManualSubmitWhilePreparingIsIgnored(mode: ChatDeliveryMode) async {
            let service = TestChatService(mode: .complete)
            let settings = TestChatFixtures.appSettings()
            settings.currentWorkspace = Self.testWorkspace()
            let contextProvider = TestChatContextProvider(shouldBlock: true)
            let session = ChatSessionController(
                modelID: "default-model",
                effort: "medium",
                service: service,
                settings: settings,
                contextProvider: contextProvider
            )
            session.composer.draft = "Question"
            session.deliveryMode = mode

            session.sendDraft()
            await waitUntil { contextProvider.requestCount == 1 }
            #expect(session.turnControl.isPreparingTurn)

            session.sendDraft()
            #expect(session.turnControl.pendingManualInputs.isEmpty)

            contextProvider.resume()
            await waitUntil { !session.turnControl.isGenerating }
            #expect(await service.sentTextBlocks == [["Question"]])
            #expect(session.timeline.messages.filter { $0.role == .user }.map(\.text) == ["Question"])
        }

        @Test(arguments: [ChatDeliveryMode.steer, .queue], [false, true])
        func freshlyRetypedIdenticalDraftIsQueuedDuringPreparation(mode: ChatDeliveryMode, blocksContext: Bool) async throws {
            let service = TestChatService(mode: .delayTurnHandleIgnoringCancellation)
            let settings = TestChatFixtures.appSettings()
            settings.currentWorkspace = Self.testWorkspace()
            let contextProvider = TestChatContextProvider(shouldBlock: blocksContext)
            let session = ChatSessionController(
                modelID: "default-model",
                effort: "medium",
                service: service,
                settings: settings,
                contextProvider: contextProvider
            )
            session.composer.draft = "Question"
            session.sendDraft()
            if blocksContext {
                try #require(await pollUntil { contextProvider.requestCount == 1 })
            } else {
                try #require(await pollUntil { await service.isSendWaiting })
            }
            #expect(session.composer.draft.isEmpty)

            session.composer.draft = "Question"
            session.sendDraft(mode: mode)
            #expect(session.turnControl.pendingManualInputs.map(\.text) == ["Question"])
            session.sendDraft(mode: mode)
            #expect(session.turnControl.pendingManualInputs.count == 1)

            session.stop()
            contextProvider.resume()
            await service.resumeDelayedSend()
            try #require(await pollUntil { !session.turnControl.isGenerating && !session.turnControl.isTurnCleanupPending })
        }

        @Test
        func replacementWaitsForCancelledSendCleanup() async {
            let service = TestChatService(mode: .delayFirstSendIgnoringCancellation)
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
            session.composer.draft = "Old question"

            session.sendDraft()
            await waitUntilAsync { await service.isSendWaiting }
            session.stop()

            contextProvider.block()
            session.composer.draft = "New question"
            session.sendDraft()
            #expect(session.turnControl.pendingManualInputs.count == 1)
            #expect(contextProvider.requestCount == 1)
            #expect(await service.sentTextBlocks == [["Old question"]])

            await service.resumeDelayedSend()
            await waitUntilAsync { await service.returnedSendCount == 1 }
            await waitUntil { contextProvider.requestCount == 2 }

            #expect(session.turnControl.isPreparingTurn)
            #expect(session.turnControl.showsStandaloneThinking)
            #expect(session.composer.draft.isEmpty)
            #expect(session.timeline.messages.isEmpty)

            session.sendDraft()
            #expect(session.turnControl.pendingManualInputs.isEmpty)

            session.stop()
            contextProvider.resume()
        }

        @Test
        func completedReasoningDoesNotShowThinkingWhileResponseStreams() async {
            let service = TestChatService(mode: .block)
            let settings = AppSettings()
            settings.currentWorkspace = Self.testWorkspace()
            let session = ChatSessionController(
                modelID: "default-model",
                effort: "medium",
                service: service,
                settings: settings,
                streamingUpdateInterval: .zero
            )
            session.composer.draft = "Question"

            session.sendDraft()
            await waitUntil { session.timeline.messages.last?.text == "Partial" }

            await service.yieldBlockedEvent(.reasoningDelta(
                itemID: "reasoning-1",
                summaryIndex: 0,
                text: "More reasoning"
            ))
            await waitUntil { session.timeline.messages.last?.reasoning == "More reasoning" }

            await service.yieldBlockedEvent(.reasoningCompleted(itemID: "reasoning-1", text: "More reasoning"))
            for _ in 0 ..< 10 {
                await Task.yield()
            }
            #expect(!session.turnControl.showsStandaloneThinking)

            await service.yieldBlockedEvent(.completed(itemID: "item-1", text: "Partial"))
            await waitUntil { session.turnControl.showsStandaloneThinking }

            session.stop()
            await waitUntil { !session.turnControl.isGenerating }
        }

        @Test
        func completedResponseShowsThinkingDuringReconciliation() async {
            let service = TestChatService(mode: .complete, delaysLoad: true)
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
            await waitUntilAsync { await service.isLoadWaiting }

            #expect(session.turnControl.isGenerating)
            #expect(session.timeline.messages.last?.text == "Final answer")
            #expect(session.timeline.messages.last?.isStreaming == false)
            #expect(session.turnControl.showsStandaloneThinking)

            await service.resumeDelayedLoad()
            await waitUntil { !session.turnControl.isGenerating }
            #expect(!session.turnControl.showsStandaloneThinking)
        }

        private static func testWorkspace() -> WorkspaceRecord {
            WorkspaceRecord(
                id: .v7(),
                path: "/tmp/chat-thinking-presentation-tests",
                name: "Chat Thinking Presentation Tests",
                createdAt: .now,
                lastOpenedAt: .now
            )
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
