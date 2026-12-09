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
    struct ChatImageSessionTests {
        @Test
        func failedImageOnlySubmissionRetainsComposerAndRetryClearsAfterSuccess() async throws {
            let service = ImageChatService(supportsImages: true, sendBehavior: .failFirst)
            let session = makeSession(service: service)
            let png = try testPNGData()

            await session.prepare()
            await session.addImageData([png])
            #expect(session.composer.attachedImages.count == 1)
            #expect(session.canSend)

            session.sendDraft()
            await waitUntil { !session.turnControl.isGenerating }

            #expect(!session.turnControl.isPreparingTurn)
            #expect(session.composer.attachedImages.count == 1)
            let firstInputs = await service.sentInputs
            #expect(firstInputs.count == 1)
            guard case .imageDataURI = firstInputs[0][0] else {
                Issue.record("Expected an image-only Codex input")
                return
            }
            #expect(await service.threadNames == [L10n.chatImage])

            session.retry()
            await waitUntil { !session.turnControl.isGenerating }
            #expect(session.composer.attachedImages.isEmpty)
            let retriedInputs = await service.sentInputs
            #expect(retriedInputs.count == 2)
            #expect(retriedInputs[1] == retriedInputs[0])
        }

        @Test
        func composerChangesDuringTurnStartAreNotCleared() async throws {
            let service = ImageChatService(supportsImages: true, sendBehavior: .delayFirst)
            let session = makeSession(service: service)
            let png = try testPNGData()

            await session.prepare()
            session.composer.draft = "Original"
            await session.addImageData([png])
            session.sendDraft()
            #expect(session.composer.draft.isEmpty)
            #expect(session.composer.attachedImages.isEmpty)
            await waitUntilAsync { await service.isSendWaiting }

            session.composer.draft = "New draft"
            await session.addImageData([png])
            await service.resumeDelayedSend()
            await waitUntil { !session.turnControl.isGenerating }

            #expect(session.composer.draft == "New draft")
            #expect(session.composer.attachedImages.count == 1)
        }

        @Test
        func imageSubmissionSteersActiveTurnAndClearsAfterSuccess() async throws {
            let service = ImageChatService(supportsImages: true, sendBehavior: .block)
            let session = makeSession(service: service)
            let png = try testPNGData()

            await session.prepare()
            session.composer.draft = "Start"
            session.sendDraft()
            await waitUntil { session.turnControl.activeTurnID != nil }

            session.composer.draft = "Follow up"
            await session.addImageData([png])
            session.sendDraft()
            await waitUntilAsync { await service.steeredInputs.count == 1 }

            let steeredInputs = await service.steeredInputs[0]
            #expect(steeredInputs.last?.isImage == true)
            #expect(session.composer.draft.isEmpty)
            #expect(session.composer.attachedImages.isEmpty)
            await service.completeBlockedTurn()
            await waitUntil { !session.turnControl.isGenerating }
        }

        @Test
        func repeatedSendDoesNotDuplicateManualSubmissionWhileSteering() async throws {
            let service = ImageChatService(supportsImages: true, sendBehavior: .blockSteer)
            let session = makeSession(service: service)
            let png = try testPNGData()

            await session.prepare()
            session.composer.draft = "Start"
            session.sendDraft()
            await waitUntil { session.turnControl.activeTurnID != nil }

            session.composer.draft = "Follow up"
            await session.addImageData([png])
            session.sendDraft()
            await waitUntilAsync { await service.isSteerWaiting }

            session.sendDraft()
            await service.resumeDelayedSteer()
            await waitUntilAsync { await service.steeredInputs.count == 1 }
            for _ in 0 ..< 10 {
                await Task.yield()
            }

            #expect(await service.steeredInputs.count == 1)
            await service.completeBlockedTurn()
            await waitUntil { !session.turnControl.isGenerating }
        }

        @Test
        func steerCompletionDoesNotRestoreThinkingAfterOutputStarts() async {
            let service = ImageChatService(supportsImages: true, sendBehavior: .blockSteer)
            let session = makeSession(service: service)

            session.composer.draft = "Start"
            session.sendDraft()
            await waitUntil { session.turnControl.activeTurnID != nil }

            session.composer.draft = "Follow up"
            session.sendDraft()
            await waitUntilAsync { await service.isSteerWaiting }

            await service.yieldBlockedEvent(.delta(itemID: "response", text: "Output while steering"))
            await waitUntil { session.timeline.messages.last?.text == "Output while steering" }
            #expect(!session.turnControl.showsStandaloneThinking)

            await service.resumeDelayedSteer()
            await waitUntil { session.timeline.messages.filter { $0.role == .user }.count == 2 }
            #expect(!session.turnControl.showsStandaloneThinking)

            await service.completeBlockedTurn()
            await waitUntil { !session.turnControl.isGenerating }
        }

        @Test
        func staleSteerCompletionDoesNotMutateStoppedSession() async {
            let service = ImageChatService(supportsImages: true, sendBehavior: .blockSteer)
            let session = makeSession(service: service)

            session.composer.draft = "Start"
            session.sendDraft()
            await waitUntil { session.turnControl.activeTurnID != nil }

            session.composer.draft = "Follow up"
            session.sendDraft()
            await waitUntilAsync { await service.isSteerWaiting }

            session.stop()
            await waitUntil { !session.turnControl.isGenerating }
            await service.resumeDelayedSteer()
            for _ in 0 ..< 10 {
                await Task.yield()
            }

            #expect(session.timeline.messages.filter { $0.role == .user }.map(\.text) == ["Start"])
            #expect(session.composer.draft == "Follow up")
            #expect(!session.turnControl.showsStandaloneThinking)
        }

        @Test
        func meetingReferenceTextPrecedesMultipleImages() async throws {
            let service = ImageChatService(supportsImages: true)
            let session = makeSession(service: service)
            let png = try testPNGData()
            let meetingID = UUID.v7()

            await session.prepare()
            session.addMeetingReference(ChatMeetingReference(
                id: meetingID,
                name: "Planning",
                recordingStartedAt: .now
            ))
            session.composer.draft = "Explain these"
            await session.addImageData([png, png])
            session.sendDraft()
            await waitUntil { !session.turnControl.isGenerating }

            let inputs = await service.sentInputs[0]
            #expect(inputs.count == 3)
            #expect(inputs[0] == .text("meeting:\(TypeID.encode(meetingID, as: .meeting)) Explain these"))
            #expect(inputs[1].isImage)
            #expect(inputs[2].isImage)
        }

        @Test(arguments: [false, true])
        func compactRejectsImagesWithoutClearingTheComposer(running: Bool) async throws {
            let service = ImageChatService(supportsImages: true, sendBehavior: .block)
            let session = makeSession(service: service)
            await session.prepare()
            if running {
                session.composer.draft = "Start"
                session.sendDraft()
                await waitUntil { session.turnControl.activeTurnID != nil }
            }
            session.composer.draft = "/compact include this picture"
            try await session.addImageData([testPNGData()])
            let images = session.composer.attachedImages
            session.sendDraft()
            #expect(!session.canSend)
            #expect(session.attachmentValidationMessage == L10n.chatCompactDoesNotSupportImages)
            #expect(session.composer.draft == "/compact include this picture")
            #expect(session.composer.attachedImages == images)
            #expect(session.turnControl.pendingManualInputs.isEmpty)
            #expect(await service.sentInputs.count == (running ? 1 : 0))
            if running {
                await service.completeBlockedTurn()
                await waitUntil { !session.turnControl.isGenerating }
            }
        }

        @Test
        func queuedCompactWithImagesRemainsAvailableForEditing() async {
            let service = ImageChatService(supportsImages: true)
            let session = makeSession(service: service)
            await session.prepare()
            let image = ChatImageAttachment(data: Data([1]), mimeType: "image/png")
            let queued = ChatManualSubmission(deliveryMode: .queue, text: "/compact", images: [image])
            session.turnControl.pendingManualInputs = [queued]
            session.processPendingInputIfPossible()
            #expect(session.turnControl.pendingManualInputs == [queued])
            #expect(!session.turnControl.isGenerating)
            #expect(session.turnControl.noticeMessage == L10n.chatCompactDoesNotSupportImages)
            #expect(await service.sentInputs.isEmpty)
            #expect(!session.canSendPendingInput(queued))
            session.beginEditingPendingInput(id: queued.id)
            #expect(session.composer.pendingInputEditImages == [image])
            session.savePendingInput(id: queued.id, draft: "/compact", images: [])
            await waitUntilAsync { await service.sentInputs.count == 1 }
            await waitUntil { !session.turnControl.isGenerating }
            #expect(session.turnControl.pendingManualInputs.isEmpty)
            #expect(await service.sentInputs == [[.text("/compact")]])
        }

        @Test
        func directCompactSubmissionRejectsImagesBeforePreparation() async {
            let service = ImageChatService(supportsImages: true)
            let session = makeSession(service: service)
            let image = ChatImageAttachment(data: Data([1]), mimeType: "image/png")
            session.submit("/compact", images: [image])
            #expect(!session.turnControl.isGenerating)
            #expect(session.turnControl.noticeMessage == L10n.chatCompactDoesNotSupportImages)
            #expect(await service.sentInputs.isEmpty)
        }

        @Test
        func imageLimitAndTextOnlyModelBlockSending() async throws {
            let service = ImageChatService(supportsImages: false)
            let session = makeSession(service: service)
            let png = try testPNGData()

            await session.addImageData(Array(repeating: png, count: 11))
            #expect(!session.canSend)
            await session.prepare()

            #expect(session.composer.attachedImages.count == 10)
            #expect(!session.canSend)
            #expect(session.attachmentValidationMessage == L10n.chatModelDoesNotSupportImages)
        }

        @Test
        func retryStopsAfterSwitchingToTextOnlyModel() async throws {
            let service = ImageChatService(supportsImages: true, sendBehavior: .failFirst)
            let session = makeSession(service: service)
            let png = try testPNGData()

            await session.prepare()
            await session.addImageData([png])
            session.sendDraft()
            await waitUntil { !session.turnControl.isGenerating }

            session.selectModel("text-only-model")
            session.retry()
            await Task.yield()

            #expect(await service.sentInputs.count == 1)
            #expect(session.composer.attachedImages.count == 1)
            #expect(session.attachmentValidationMessage == L10n.chatModelDoesNotSupportImages)
        }

        private func makeSession(service: ImageChatService) -> ChatSessionController {
            let settings = TestChatFixtures.appSettings()
            settings.currentWorkspace = WorkspaceRecord(
                id: .v7(),
                path: "/tmp/chat-image-test-workspace",
                name: "Chat Image Test",
                createdAt: .now,
                lastOpenedAt: .now
            )
            let session = ChatSessionController(
                modelID: "default-model",
                effort: "medium",
                service: service,
                settings: settings
            )
            session.deliveryMode = .steer
            return session
        }

        private func testPNGData() throws -> Data {
            try #require(Data(base64Encoded:
                "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAusB9Y9Zl2sAAAAASUVORK5CYII="
            ))
        }

        private func waitUntil(_ predicate: @MainActor () -> Bool) async {
            if await pollUntil({ predicate() }) { return }
            Issue.record("Timed out waiting for chat image state")
        }

        private func waitUntilAsync(_ predicate: @escaping @Sendable () async -> Bool) async {
            if await pollUntil({ await predicate() }) { return }
            Issue.record("Timed out waiting for async chat image state")
        }
    }

    actor ImageChatService: ChatServicing {
        nonisolated let modelChanges = RevisionSignal()
        enum SendBehavior {
            case complete
            case failFirst
            case delayFirst
            case delayFirstWithoutTurn
            case block
            case blockSteer
        }

        let supportsImages: Bool
        let sendBehavior: SendBehavior
        private(set) var sentInputs: [[AgentInput]] = []
        private(set) var steeredInputs: [[AgentInput]] = []
        private(set) var threadNames: [String] = []
        private var delayedSendContinuation: CheckedContinuation<Void, Never>?
        private var delayedSteerContinuation: CheckedContinuation<Void, Never>?
        private var blockedTurnContinuation: AsyncThrowingStream<ChatTurnEvent, any Error>.Continuation?

        var isSendWaiting: Bool { delayedSendContinuation != nil }
        var isSteerWaiting: Bool { delayedSteerContinuation != nil }

        init(supportsImages: Bool, sendBehavior: SendBehavior = .complete) {
            self.supportsImages = supportsImages
            self.sendBehavior = sendBehavior
        }

        func models(forceRefresh _: Bool) async throws -> [AIModel] {
            let selectedModel = AIModel(
                id: "default",
                model: "default-model",
                displayName: "Default",
                description: "",
                hidden: false,
                isDefault: true,
                supportedReasoningEfforts: [],
                defaultReasoningEffort: "medium",
                inputModalities: supportsImages ? ["text", "image"] : ["text"]
            )
            guard supportsImages else { return [selectedModel] }
            return [
                selectedModel,
                AIModel(
                    id: "text-only",
                    model: "text-only-model",
                    displayName: "Text only",
                    description: "",
                    hidden: false,
                    isDefault: false,
                    supportedReasoningEfforts: [],
                    defaultReasoningEffort: "medium",
                    inputModalities: ["text"]
                ),
            ]
        }

        func listThreads(cursor _: String?) async throws -> ChatThreadPage {
            ChatThreadPage(threads: [], nextCursor: nil)
        }

        func loadThread(id: String) async throws -> ChatThread {
            ChatThread(id: id, title: L10n.chatImage, messages: [], model: nil, reasoningEffort: nil)
        }

        func resumeThread(id: String) async throws -> ChatThread {
            try await loadThread(id: id)
        }

        func startThread(model _: String?, effort: String) async throws -> ChatThread {
            ChatThread(
                id: "thread-image",
                title: "",
                messages: [],
                model: "default-model",
                reasoningEffort: effort
            )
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
            sentInputs.append(inputs)
            if sendBehavior == .failFirst, sentInputs.count == 1 {
                throw PiRuntimeError.invalidProtocolResponse
            }
            if sendBehavior == .delayFirst || sendBehavior == .delayFirstWithoutTurn, sentInputs.count == 1 {
                await withCheckedContinuation { continuation in
                    delayedSendContinuation = continuation
                }
            }
            let (stream, continuation) = AsyncThrowingStream<ChatTurnEvent, any Error>.makeStream()
            if sendBehavior != .delayFirstWithoutTurn || sentInputs.count != 1 {
                continuation.yield(.started(turnID: "turn-image"))
            }
            if sendBehavior == .block || sendBehavior == .blockSteer {
                blockedTurnContinuation = continuation
            } else {
                continuation.yield(.completed(itemID: nil, text: nil))
                continuation.finish()
            }
            return stream
        }

        func respondToApproval(id _: String, decision _: ChatApprovalDecision) async {}
        func steer(threadID _: String, turnID _: String, inputs: [AgentInput]) async throws {
            steeredInputs.append(inputs)
            if sendBehavior == .blockSteer {
                await withCheckedContinuation { continuation in
                    delayedSteerContinuation = continuation
                }
            }
        }

        func interrupt(threadID _: String, turnID _: String) async {}
        func unsubscribe(threadID _: String) async {}

        func resumeDelayedSend() {
            delayedSendContinuation?.resume()
            delayedSendContinuation = nil
        }

        func resumeDelayedSteer() {
            delayedSteerContinuation?.resume()
            delayedSteerContinuation = nil
        }

        func yieldBlockedEvent(_ event: ChatTurnEvent) {
            blockedTurnContinuation?.yield(event)
        }

        func completeBlockedTurn() {
            blockedTurnContinuation?.yield(.completed(itemID: nil, text: nil))
            blockedTurnContinuation?.finish()
            blockedTurnContinuation = nil
        }
    }
#endif
