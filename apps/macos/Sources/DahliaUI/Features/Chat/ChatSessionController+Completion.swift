import DahliaAI
import DahliaDomain
import DahliaFoundation
import Foundation
import Observation

package extension ChatSessionModel {
    func finishGeneration(
        submissionID: UUID?
    ) {
        guard activeSubmissionID == submissionID else { return }
        let restoresQueuedInput = isStopRequested && preparingSubmission?.fromQueue == true
        if restoresQueuedInput, let preparingSubmission {
            requeue(preparingSubmission.input)
        }
        if !hasComposerContent, pendingImagePreparationCount == 0, pendingManualInputs.isEmpty,
           let snapshot = preparingManualComposerSnapshot {
            draft = snapshot.draft
            selectedMeetingReferenceIDs = snapshot.referenceIDs
            selectedThreadReferences = snapshot.threadReferences
            attachedImages = snapshot.images
        }
        // A cancelled direct submission returns to the composer; failed and queued inputs retain their own intent.
        if isStopRequested, !restoresQueuedInput, preparingSubmission?.input.startsFreshSession == true { startsFreshSession = true }
        preparingSubmission = nil
        preparingUserMessage = nil
        historySynchronizationGeneration += 1
        // What this view showed to the end needs no reload; it also holds what history does not, such as command notices.
        if !lostRunEvents, let runID = activeTurnHandleID { displayedRunID = runID }
        isFollowingRun = false
        isGenerating = false
        endCompaction(nil)
        toolActivity = nil
        isPreparingTurn = false
        pendingApprovals.removeAll()
        pendingUserInput = nil
        approvalDecisionReadyID = nil
        approvalRearmTask?.cancel()
        approvalRearmTask = nil
        preparingManualComposerSnapshot = nil
        activeOutputItemIDs.removeAll()
        isAwaitingTurnOutput = false
        isFinalizingTurn = false
        activeTurnID = nil
        activeTurnHandleID = nil
        respondingApprovalID = nil
        respondingUserInputID = nil
        isStopRequested = false
        activeTurnSupportsImages = nil
        activeTurnIsCommand = false
        activeSubmissionID = nil
        activeResponseID = nil
        turnTask = nil
        unsubscribeIfPossible()
        processPendingInputIfPossible()
        notifyGenerationCompletionIfIdle()
        Task { await self.synchronizeThread() }
    }

    func notifyGenerationCompletionIfIdle() {
        guard !hasPendingGenerationWork else { return }
        generationCompletionHandler?()
    }

    func rearmNextApprovalAfterInteractionBoundary() {
        approvalRearmTask?.cancel()
        guard let nextID = pendingApprovals.first?.id else {
            approvalDecisionReadyID = nil
            approvalRearmTask = nil
            return
        }
        approvalDecisionReadyID = nil
        approvalRearmTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled,
                  self?.pendingApprovals.first?.id == nextID else { return }
            self?.approvalDecisionReadyID = nextID
            self?.approvalRearmTask = nil
        }
    }

    func resolvePendingApproval(_ id: String) {
        let wasPresented = pendingApprovals.first?.id == id
        pendingApprovals.removeAll { $0.id == id }
        if respondingApprovalID == id {
            respondingApprovalID = nil
        }
        if wasPresented {
            rearmNextApprovalAfterInteractionBoundary()
        }
    }

    func resolvePendingUserInput(_ id: String) {
        guard pendingUserInput?.id == id else { return }
        pendingUserInput = nil
        respondingUserInputID = nil
    }

    static let maximumEventsBetweenYields = 64

    struct MissingThreadRetry {
        package let threadID: String
        package let inputs: [AgentInput]
        package let model: String?
        package let effort: String
        package let approvalMethod: ChatApprovalMethod

        package init(threadID: String, inputs: [AgentInput], model: String? = nil, effort: String, approvalMethod: ChatApprovalMethod) {
            self.threadID = threadID
            self.inputs = inputs
            self.model = model
            self.effort = effort
            self.approvalMethod = approvalMethod
        }
    }

    func consumeTurnEventsRecoveringMissingThread(
        _ turn: ChatTurnHandle,
        retry: MissingThreadRetry,
        accumulator: ChatTurnAccumulator,
        updateLimiter: ChatStreamingUpdateLimiter,
        submissionID: UUID

    ) async throws -> Bool {
        do {
            return try await consumeTurnEvents(
                turn.events,
                accumulator: accumulator,
                updateLimiter: updateLimiter,
                submissionID: submissionID

            )
        } catch let error as PiRuntimeError where error.isThreadNotFound {
            let thread = try await service.resumeThread(id: retry.threadID)
            try ensureSubmissionCanContinue(submissionID)
            apply(thread, preservingPendingMessages: true)
            syncedApprovalMethod = thread.approvalMethod
            let retryTurn = try await requestTurnHandle(
                threadID: thread.id,
                inputs: retry.inputs,
                model: retry.model,
                effort: retry.effort,
                approvalMethod: retry.approvalMethod
            )
            applyEffectiveApprovalMethod(
                retryTurn.approvalMethod ?? retry.approvalMethod,
                requested: retry.approvalMethod
            )
            try ensureSubmissionCanContinue(submissionID)
            let previousRunID = activeTurnHandleID
            activeTurnHandleID = retryTurn.id
            for index in messages.indices where previousRunID != nil && messages[index].runID == previousRunID {
                messages[index].runID = retryTurn.id
            }
            return try await consumeTurnEvents(
                retryTurn.events,
                accumulator: accumulator,
                updateLimiter: updateLimiter,
                submissionID: submissionID

            )
        }
    }

    func requestTurnHandle(
        threadID: String,
        inputs: [AgentInput],
        model: String?,
        effort: String,
        approvalMethod: ChatApprovalMethod,
        startsFreshSession: Bool = false
    ) async throws -> ChatTurnHandle {
        isRequestingTurnHandle = true
        defer { isRequestingTurnHandle = false }
        return try await service.beginTurn(
            threadID: threadID,
            inputs: inputs,
            model: model,
            effort: effort,
            approvalMethod: approvalMethod,
            startsFreshSession: startsFreshSession
        )
    }
}
