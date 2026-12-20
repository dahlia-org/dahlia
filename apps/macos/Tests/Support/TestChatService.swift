import DahliaAI
import DahliaDomain
import DahliaFoundation
import Foundation
import Testing

#if canImport(Testing)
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

        private(set) var reauthenticatedProviders: [String] = []
        var reauthenticationSucceeds = false
        var reauthenticationError: PiRuntimeError?
        private var delaysReauthentication = false
        private(set) var isReauthenticationWaiting = false

        func configureReauthentication(succeeds: Bool, error: PiRuntimeError? = nil, delays: Bool = false) {
            reauthenticationSucceeds = succeeds
            reauthenticationError = error
            delaysReauthentication = delays
        }

        func reauthenticateProvider(_ providerID: String, openURL _: @escaping @Sendable (URL) async -> Bool) async throws -> Bool {
            reauthenticatedProviders.append(providerID)
            if delaysReauthentication {
                isReauthenticationWaiting = true
                defer { isReauthenticationWaiting = false }
                let waiting = AsyncStream<Void> { _ in }
                for await _ in waiting {}
                try Task.checkCancellation()
            }
            if let reauthenticationError { throw reauthenticationError }
            return reauthenticationSucceeds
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
