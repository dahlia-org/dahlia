import DahliaAI
import DahliaDomain
import DahliaFoundation
import Foundation
import Observation

package extension ChatSessionModel {

    /// Binding is independent of model startup, title preparation, and live-intake lifetime.
    func setBackendThreadDidBindHandler(_ handler: @escaping @MainActor (String) -> Void) {
        backendThreadDidBindHandler = handler
        if let backendThreadID { handler(backendThreadID) }
    }

    func setThreadDidStartHandler(_ handler: @escaping @MainActor () -> Void) {
        threadDidStartHandler = handler
    }

    func setGenerationCompletionHandler(_ handler: @escaping @MainActor () -> Void) {
        generationCompletionHandler = handler
    }

    /// Add a removable reference to another conversation.
    func addThreadReference(_ thread: ChatThreadSummary) {
        guard !selectedThreadReferences.contains(where: { $0.id == thread.id }) else { return }
        selectedThreadReferences.append(thread)
    }

    func referenceThreads(cursor: String?) async throws -> ChatThreadPage {
        guard isBoundToCurrentAccount else { throw PiRuntimeError.backendResetForSafety }
        return try await service.listThreads(cursor: cursor)
    }

    /// Follows the service's state of this thread: reloads history when a run this view did not show has settled, and
    /// attaches to a run that is active. Nothing else changes this view, so another thread's activity never does.
    func synchronizeThread() async {
        guard canSynchronizeHistory, let threadID = backendThreadID else { return }
        historySynchronizationGeneration += 1
        let generation = historySynchronizationGeneration
        let state = runtimeState
        do {
            var attachment: ChatTurnHandle?
            if state?.status != "settled", state?.status != "queued" { attachment = try await service.attach(threadID: threadID) }
            // A run this view already showed to its end, such as one it just stopped, is not followed again while it winds down.
            if let id = attachment?.id, id == displayedRunID { return }
            guard let handle = attachment else {
                let settledUnseen = state.map { $0.status == "settled" && $0.turnID != displayedRunID && $0.turnID != synchronizedRunID } ?? false
                guard settledUnseen || lostRunEvents else { return }
                let thread = try await service.loadThread(id: threadID)
                guard generation == historySynchronizationGeneration,
                      canSynchronizeHistory else { return }
                if let state, state.status == "settled" { synchronizedRunID = state.turnID }
                lostRunEvents = false
                apply(thread, keepingSelection: true)
                return
            }
            guard generation == historySynchronizationGeneration,
                  canFollowHistory else { return }
            try await ensureThreadLease(threadID)
            guard generation == historySynchronizationGeneration,
                  canFollowHistory else { return }
            let (submissionID, responseID) = beginFollowingRun(handle)
            turnTask = Task { [weak self] in
                guard let self else { return }
                await followAttachedTurn(handle, responseID: responseID, submissionID: submissionID)
            }
        } catch {
            if generation == historySynchronizationGeneration, !isReleased { errorMessage = error.localizedDescription }
        }
    }

    func release(stoppingRun: Bool = false) {
        guard !isReleased else { return }
        isReleased = true
        restoreTask?.cancel()
        steerTask?.cancel()
        steerTask = nil
        pendingManualInputs.removeAll()
        if isGenerating {
            if stoppingRun {
                stop()
            } else if !isRequestingTurnHandle {
                turnTask?.cancel()
                finishGeneration(submissionID: activeSubmissionID)
            }
        }
        unsubscribeIfPossible()
    }

    func addImageData(_ dataItems: [Data]) async {
        guard !isReleased, !Task.isCancelled else { return }
        let acceptedData = acceptedImageCandidates(from: dataItems)
        guard !acceptedData.isEmpty else { return }

        pendingImagePreparationCount += acceptedData.count
        defer { pendingImagePreparationCount -= acceptedData.count }
        let processedImages = await ChatImageProcessor.process(acceptedData)
        guard !isReleased, !Task.isCancelled else { return }
        let images = processedImages.compactMap(\.self)
        attachedImages.append(contentsOf: images)
        let failedCount = acceptedData.count - images.count
        if failedCount > 0 {
            noticeMessage = L10n.chatImagesUnavailable(failedCount)
        }
    }

    func addImageURLs(_ urls: [URL]) async {
        guard !isReleased, !Task.isCancelled else { return }
        let acceptedURLs = acceptedImageCandidates(from: urls)
        guard !acceptedURLs.isEmpty else { return }

        pendingImagePreparationCount += acceptedURLs.count
        defer { pendingImagePreparationCount -= acceptedURLs.count }
        let accessedURLs = acceptedURLs.filter { $0.startAccessingSecurityScopedResource() }
        defer {
            for url in accessedURLs {
                url.stopAccessingSecurityScopedResource()
            }
        }
        let processedImages = await ChatImageProcessor.process(acceptedURLs)
        guard !isReleased, !Task.isCancelled else { return }
        let images = processedImages.compactMap(\.self)
        attachedImages.append(contentsOf: images)
        let failedCount = acceptedURLs.count - images.count
        if failedCount > 0 {
            noticeMessage = L10n.chatImagesUnavailable(failedCount)
        }
    }

    func removeAttachedImage(id: UUID) {
        attachedImages.removeAll { $0.id == id }
    }

    func reportImageAttachmentFailure() {
        noticeMessage = L10n.chatImagesUnavailable(1)
    }

    private var canFollowHistory: Bool { isBoundToCurrentAccount && !isReleased && !isGenerating }
    private var canSynchronizeHistory: Bool { canFollowHistory && !isRestoring }

    private func followAttachedTurn(_ handle: ChatTurnHandle, responseID: String, submissionID: UUID) async {
        let accumulator = ChatTurnAccumulator()
        let limiter = ChatStreamingUpdateLimiter(minimumInterval: streamingUpdateInterval) { [weak self, accumulator] in
            self?.updateTurnResponse(id: responseID, from: accumulator)
        }
        do {
            _ = try await consumeTurnEvents(handle.events, accumulator: accumulator, updateLimiter: limiter, submissionID: submissionID)
            limiter.submit(force: true)
            completeTurnResponse(responseID: responseID, accumulator: accumulator)
            if !isReleased { await reconcileFromRollout(preservingReasoningFrom: responseID, submissionID: submissionID) }
        } catch is CancellationError {
            limiter.submit(force: true)
            completeTurnResponse(responseID: responseID, accumulator: accumulator)
        } catch {
            limiter.submit(force: true)
            completeTurnResponse(responseID: responseID, accumulator: accumulator)
            errorMessage = error.localizedDescription
        }
        finishGeneration(submissionID: submissionID)
    }

    private func beginFollowingRun(_ handle: ChatTurnHandle) -> (UUID, String) {
        if let snapshot = handle.snapshot { apply(snapshot, keepingSelection: true) }
        lostRunEvents = false
        isFollowingRun = true
        let submissionID = UUID.v7()
        let responseID = UUID.v7().uuidString
        activeSubmissionID = submissionID
        activeTurnHandleID = handle.id
        activeTurnIsCommand = handle.isCommand
        isGenerating = true
        isAwaitingTurnOutput = true
        isStopRequested = false
        if let method = handle.approvalMethod { selectedApprovalMethod = method
            syncedApprovalMethod = method
        }
        messages.append(ChatMessage(
            id: responseID,
            role: .assistant,
            text: "",
            isStreaming: true,
            runID: activeTurnHandleID,
            timestamp: .now
        ))
        activeResponseID = responseID
        return (submissionID, responseID)
    }

}

extension ChatSessionModel {}
