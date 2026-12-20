import DahliaAI
import DahliaDomain
import DahliaFoundation
import Foundation
import Observation

package extension ChatSessionController {
    func finishGeneration(
        submissionID: UUID?
    ) {
        guard turnControl.activeSubmissionID == submissionID else { return }
        let restoresQueuedInput = turnControl.isStopRequested && turnControl.preparingSubmission?.fromQueue == true
        if restoresQueuedInput, let preparingSubmission = turnControl.preparingSubmission {
            requeue(preparingSubmission.input)
        }
        if !composer.hasComposerContent, composer.pendingImagePreparationCount == 0, turnControl.pendingManualInputs.isEmpty,
           let snapshot = turnControl.preparingManualComposerSnapshot {
            composer.draft = snapshot.draft
            composer.selectedMeetingReferenceIDs = snapshot.referenceIDs
            composer.selectedThreadReferences = snapshot.threadReferences
            composer.attachedImages = snapshot.images
        }
        // A cancelled direct submission returns to the composer; failed and queued inputs retain their own intent.
        if turnControl.isStopRequested, !restoresQueuedInput,
           turnControl.preparingSubmission?.input.startsFreshSession == true { composer.startsFreshSession = true }
        turnControl.preparingSubmission = nil
        timeline.preparingUserMessage = nil
        timeline.historySynchronizationGeneration += 1
        // What this view showed to the end needs no reload; it also holds what history does not, such as command notices.
        if !turnControl.lostRunEvents, let runID = turnControl.activeTurnHandleID { turnControl.displayedRunID = runID }
        turnControl.isFollowingRun = false
        turnControl.isGenerating = false
        turnControl.isReauthenticating = false
        if turnControl.noticeMessage == L10n.piReconnecting { turnControl.noticeMessage = nil }
        endCompaction(nil)
        turnControl.toolActivity = nil
        turnControl.isPreparingTurn = false
        approval.pendingApprovals.removeAll()
        approval.pendingUserInput = nil
        approval.approvalDecisionReadyID = nil
        approval.approvalRearmTask?.cancel()
        approval.approvalRearmTask = nil
        turnControl.preparingManualComposerSnapshot = nil
        turnControl.activeOutputItemIDs.removeAll()
        turnControl.isAwaitingTurnOutput = false
        turnControl.isFinalizingTurn = false
        turnControl.activeTurnID = nil
        turnControl.activeTurnHandleID = nil
        approval.respondingApprovalID = nil
        approval.respondingUserInputID = nil
        turnControl.isStopRequested = false
        turnControl.activeTurnSupportsImages = nil
        turnControl.activeTurnDefersSteering = false
        turnControl.activeSubmissionID = nil
        turnControl.activeResponseID = nil
        turnControl.turnTask = nil
        unsubscribeIfPossible()
        processPendingInputIfPossible()
        notifyGenerationCompletionIfIdle()
        Task { await self.synchronizeThread() }
    }

    func notifyGenerationCompletionIfIdle() {
        guard !hasPendingGenerationWork else { return }
        generationCompletionHandler?()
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
            approval.syncedApprovalMethod = thread.approvalMethod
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
            let previousRunID = turnControl.activeTurnHandleID
            turnControl.activeTurnHandleID = retryTurn.id
            for index in timeline.messages.indices where previousRunID != nil && timeline.messages[index].runID == previousRunID {
                timeline.messages[index].runID = retryTurn.id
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
        turnControl.isRequestingTurnHandle = true
        defer { turnControl.isRequestingTurnHandle = false }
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
