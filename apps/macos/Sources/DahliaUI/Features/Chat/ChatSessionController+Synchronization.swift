import DahliaAI
import DahliaDomain
import DahliaFoundation
import Foundation
import Observation

package extension ChatSessionController {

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
        guard !composer.selectedThreadReferences.contains(where: { $0.id == thread.id }) else { return }
        composer.selectedThreadReferences.append(thread)
    }

    func referenceThreads(cursor: String?) async throws -> ChatThreadPage {
        guard isBoundToCurrentAccount else { throw PiRuntimeError.backendResetForSafety }
        return try await service.listThreads(cursor: cursor)
    }

    /// Follows the service's state of this thread: reloads history when a run this view did not show has settled, and
    /// attaches to a run that is active. Nothing else changes this view, so another thread's activity never does.
    func synchronizeThread() async {
        guard canSynchronizeHistory, let threadID = backendThreadID else { return }
        timeline.historySynchronizationGeneration += 1
        let generation = timeline.historySynchronizationGeneration
        let state = turnControl.runtimeState
        do {
            var attachment: ChatTurnHandle?
            if state?.status != "settled", state?.status != "queued" { attachment = try await service.attach(threadID: threadID) }
            // A run this view already showed to its end, such as one it just stopped, is not followed again while it winds down.
            if let id = attachment?.id, id == turnControl.displayedRunID { return }
            guard let handle = attachment else {
                let settledUnseen = state
                    .map { $0.status == "settled" && $0.turnID != turnControl.displayedRunID && $0.turnID != turnControl.synchronizedRunID } ?? false
                guard settledUnseen || turnControl.lostRunEvents else { return }
                let thread = try await service.loadThread(id: threadID)
                guard generation == timeline.historySynchronizationGeneration,
                      canSynchronizeHistory else { return }
                if let state, state.status == "settled" { turnControl.synchronizedRunID = state.turnID }
                turnControl.lostRunEvents = false
                apply(thread, keepingSelection: true)
                return
            }
            guard generation == timeline.historySynchronizationGeneration,
                  canFollowHistory else { return }
            try await ensureThreadLease(threadID)
            guard generation == timeline.historySynchronizationGeneration,
                  canFollowHistory else { return }
            let (submissionID, responseID) = beginFollowingRun(handle)
            turnControl.turnTask = Task { [weak self] in
                guard let self else { return }
                await followAttachedTurn(handle, responseID: responseID, submissionID: submissionID)
            }
        } catch {
            if generation == timeline.historySynchronizationGeneration, !turnControl.isReleased { errorMessage = error.localizedDescription }
        }
    }

    func release(stoppingRun: Bool = false) {
        guard !turnControl.isReleased else { return }
        turnControl.isReleased = true
        turnControl.restoreTask?.cancel()
        turnControl.steerTask?.cancel()
        turnControl.steerTask = nil
        turnControl.pendingManualInputs.removeAll()
        if turnControl.isGenerating {
            if stoppingRun {
                stop()
            } else if !turnControl.isRequestingTurnHandle {
                turnControl.turnTask?.cancel()
                finishGeneration(submissionID: turnControl.activeSubmissionID)
            }
        }
        unsubscribeIfPossible()
    }

    func addImageData(_ dataItems: [Data]) async {
        guard !turnControl.isReleased, !Task.isCancelled else { return }
        let acceptedData = acceptedImageCandidates(from: dataItems)
        guard !acceptedData.isEmpty else { return }

        composer.pendingImagePreparationCount += acceptedData.count
        defer { composer.pendingImagePreparationCount -= acceptedData.count }
        let processedImages = await ChatImageProcessor.process(acceptedData)
        guard !turnControl.isReleased, !Task.isCancelled else { return }
        let images = processedImages.compactMap(\.self)
        composer.attachedImages.append(contentsOf: images)
        let failedCount = acceptedData.count - images.count
        if failedCount > 0 {
            turnControl.noticeMessage = L10n.chatImagesUnavailable(failedCount)
        }
    }

    func addImageURLs(_ urls: [URL]) async {
        guard !turnControl.isReleased, !Task.isCancelled else { return }
        let acceptedURLs = acceptedImageCandidates(from: urls)
        guard !acceptedURLs.isEmpty else { return }

        composer.pendingImagePreparationCount += acceptedURLs.count
        defer { composer.pendingImagePreparationCount -= acceptedURLs.count }
        let accessedURLs = acceptedURLs.filter { $0.startAccessingSecurityScopedResource() }
        defer {
            for url in accessedURLs {
                url.stopAccessingSecurityScopedResource()
            }
        }
        let processedImages = await ChatImageProcessor.process(acceptedURLs)
        guard !turnControl.isReleased, !Task.isCancelled else { return }
        let images = processedImages.compactMap(\.self)
        composer.attachedImages.append(contentsOf: images)
        let failedCount = acceptedURLs.count - images.count
        if failedCount > 0 {
            turnControl.noticeMessage = L10n.chatImagesUnavailable(failedCount)
        }
    }

    func removeAttachedImage(id: UUID) {
        composer.attachedImages.removeAll { $0.id == id }
    }

    func reportImageAttachmentFailure() {
        turnControl.noticeMessage = L10n.chatImagesUnavailable(1)
    }

    private var canFollowHistory: Bool { isBoundToCurrentAccount && !turnControl.isReleased && !turnControl.isGenerating }
    private var canSynchronizeHistory: Bool { canFollowHistory && !turnControl.isRestoring }

    private func followAttachedTurn(_ handle: ChatTurnHandle, responseID: String, submissionID: UUID) async {
        let accumulator = ChatTurnAccumulator()
        let limiter = ChatStreamingUpdateLimiter(minimumInterval: streamingUpdateInterval) { [weak self, accumulator] in
            self?.timeline.updateTurnResponse(id: responseID, from: accumulator)
        }
        do {
            _ = try await consumeTurnEvents(handle.events, accumulator: accumulator, updateLimiter: limiter, submissionID: submissionID)
            limiter.submit(force: true)
            timeline.completeTurnResponse(responseID: responseID, accumulator: accumulator)
            if !turnControl.isReleased { await reconcileFromRollout(preservingReasoningFrom: responseID, submissionID: submissionID) }
        } catch is CancellationError {
            limiter.submit(force: true)
            timeline.completeTurnResponse(responseID: responseID, accumulator: accumulator)
        } catch {
            limiter.submit(force: true)
            timeline.completeTurnResponse(responseID: responseID, accumulator: accumulator)
            errorMessage = error.localizedDescription
        }
        finishGeneration(submissionID: submissionID)
    }

    private func beginFollowingRun(_ handle: ChatTurnHandle) -> (UUID, String) {
        if let snapshot = handle.snapshot { apply(snapshot, keepingSelection: true) }
        turnControl.lostRunEvents = false
        turnControl.isFollowingRun = true
        let submissionID = UUID.v7()
        let responseID = UUID.v7().uuidString
        turnControl.activeSubmissionID = submissionID
        turnControl.activeTurnHandleID = handle.id
        turnControl.activeTurnIsCommand = handle.isCommand
        turnControl.isGenerating = true
        turnControl.isAwaitingTurnOutput = true
        turnControl.isStopRequested = false
        if let method = handle.approvalMethod { approval.selectedApprovalMethod = method
            approval.syncedApprovalMethod = method
        }
        timeline.messages.append(ChatMessage(
            id: responseID,
            role: .assistant,
            text: "",
            isStreaming: true,
            runID: turnControl.activeTurnHandleID,
            timestamp: .now
        ))
        turnControl.activeResponseID = responseID
        return (submissionID, responseID)
    }

}

extension ChatSessionController {}
