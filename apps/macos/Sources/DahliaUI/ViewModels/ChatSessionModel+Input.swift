import DahliaAI
import DahliaDomain
import DahliaFoundation
import Foundation
import Observation

package extension ChatSessionModel {
    func selectModel(_ modelID: String) {
        selectedModelID = modelID
        persistChatModelID(modelID)
        resolveEffort()
        persistChatReasoningEffort(selectedEffort)
        processPendingInputIfPossible()
    }

    func selectEffort(_ effort: String) {
        selectedEffort = effort
        persistChatReasoningEffort(effort)
    }

    var hasApprovalMethodUpdateFailure: Bool {
        approvalMethodUpdateErrorMessage != nil
    }

    func selectApprovalMethod(_ approvalMethod: ChatApprovalMethod) {
        approvalMethodSelectionGeneration &+= 1
        guard selectedApprovalMethod != approvalMethod else { return }
        selectedApprovalMethod = approvalMethod
        if syncedApprovalMethod == approvalMethod {
            clearApprovalMethodUpdateError()
            processPendingInputIfPossible()
            return
        }
        synchronizeApprovalMethodIfNeeded()
    }

    func sendDraft() {
        sendDraft(mode: deliveryMode)
    }

    func sendDraft(commandPressed: Bool) {
        sendDraft(mode: isGenerating ? deliveryMode.resolved(commandPressed: commandPressed) : deliveryMode)
    }

    func sendDraft(mode: ChatDeliveryMode) {
        guard canSend else { return }
        if canStartFreshSession, draft.trimmingCharacters(in: .whitespacesAndNewlines) == "/" + Self.clearCommand.name {
            armFreshSession()
            return
        }
        let draftSnapshot = draft
        let referenceIDsSnapshot = selectedMeetingReferenceIDs
        let imagesSnapshot = attachedImages
        let composerSnapshot = ChatComposerSnapshot(
            draft: draftSnapshot,
            referenceIDs: referenceIDsSnapshot,
            images: imagesSnapshot,
            threadReferences: selectedThreadReferences
        )
        let text = serializedComposerText
        let submission = ChatManualSubmission(
            deliveryMode: mode,
            text: text,
            images: imagesSnapshot,
            composerSnapshot: composerSnapshot,
            // Pi dispatches commands only at the start of the message, before any Dahlia context.
            includesCurrentContext: !draftSnapshot.hasPrefix("/")
        )
        sendManualSubmission(submission)
    }

    func sendManualSubmission(
        _ submission: ChatManualSubmission,
        reportsUsage: Bool = true
    ) {
        let shouldEnqueue = isGenerating || isTurnCleanupPending
            || failedSubmission?.input.startsFreshSession == true
            || pendingManualInputs.contains(where: \.startsFreshSession)
            || (errorMessage == nil && !pendingManualInputs.isEmpty)
        if shouldEnqueue, let composerSnapshot = submission.composerSnapshot {
            let isDuplicate = (activeSteeringManualSubmission?.clearsComposerOnDelivery == true
                && activeSteeringManualSubmission?.composerSnapshot == composerSnapshot)
                || pendingManualInputs.contains(where: { $0.clearsComposerOnDelivery && $0.composerSnapshot == composerSnapshot })
            guard !isDuplicate else { return }
        }
        if reportsUsage {
            usageTelemetryReporter(.aiChatPromptSubmitted)
        }
        var submission = submission
        submission.startsFreshSession = startsFreshSession
        startsFreshSession = false
        isQueuePaused = false
        if shouldEnqueue {
            enqueueManualInput(submission)
            return
        }
        submitManualSubmission(submission)
    }

    var canDispatchPendingInputs: Bool {
        errorMessage == nil && failedSubmission?.input.startsFreshSession != true
    }

    var canSkipFailedSubmission: Bool {
        isBoundToCurrentAccount && !isReleased && !isRestoring && !needsRestore && !isGenerating && !isTurnCleanupPending
            && failedSubmission != nil && !pendingManualInputs.isEmpty && errorMessage != nil
            && errorMessage != approvalMethodUpdateErrorMessage
    }

    func skipFailedSubmissionAndResumeQueue() {
        guard canSkipFailedSubmission else { return }
        if failedSubmission?.input.startsFreshSession == true {
            pendingManualInputs[0].startsFreshSession = true
        }
        failedSubmission = nil
        errorMessage = nil
        resumeQueue()
    }

    func retry() {
        if let approvalMethodUpdateErrorMessage,
           errorMessage == approvalMethodUpdateErrorMessage {
            clearApprovalMethodUpdateError()
            synchronizeApprovalMethodIfNeeded()
            return
        }
        guard let submission = failedSubmission?.input ?? lastManualSubmission else { return }
        retryManualSubmission(submission)
    }

    func respondToApproval(id: String, decision: ChatApprovalDecision) {
        guard respondingApprovalID == nil,
              approvalDecisionReadyID == id,
              let approval = pendingApprovals.first(where: { $0.id == id }),
              approval.actions.contains(where: { $0.decision == decision })
              || approval.rejectionDecision == decision,
              let activeTurnHandleID else { return }
        respondingApprovalID = id
        Task {
            do {
                try await service.decideApproval(
                    turnID: activeTurnHandleID,
                    id: id,
                    decision: decision
                )
            } catch PiRuntimeError.approvalNoLongerPending {
                resolvePendingApproval(id)
            } catch {
                errorMessage = error.localizedDescription
                if respondingApprovalID == id {
                    respondingApprovalID = nil
                }
            }
        }
    }

    func respondToUserInput(id: String, answer: String) {
        guard respondingUserInputID == nil,
              pendingUserInput?.id == id,
              answer.nilIfBlank != nil,
              let activeTurnHandleID else { return }
        respondingUserInputID = id
        Task {
            do {
                try await service.respondToUserInput(
                    turnID: activeTurnHandleID,
                    id: id,
                    answer: answer
                )
            } catch PiRuntimeError.approvalNoLongerPending {
                resolvePendingUserInput(id)
            } catch {
                errorMessage = error.localizedDescription
                if respondingUserInputID == id {
                    respondingUserInputID = nil
                }
            }
        }
    }

    func stop() {
        isQueuePaused = true
        guard isGenerating, !isStopRequested else { return }
        isStopRequested = true
        let approvals = pendingApprovals
        let activeTask = turnTask
        let localTurnID = activeTurnHandleID
        let mustDrainActiveTask = localTurnID != nil || isRequestingTurnHandle
        let submissionID = activeSubmissionID
        isTurnCleanupPending = true
        activeTask?.cancel()
        Task {
            if let localTurnID {
                await service.stopTurn(localTurnID)
            } else {
                for approval in approvals {
                    await service.respondToApproval(id: approval.id, decision: .cancel)
                }
            }
            guard mustDrainActiveTask else {
                isTurnCleanupPending = false
                finishGeneration(submissionID: submissionID)
                return
            }
            await activeTask?.value
            pendingApprovals.removeAll()
            isTurnCleanupPending = false
            unsubscribeIfPossible()
            processPendingInputIfPossible()
            notifyGenerationCompletionIfIdle()
        }
        finalizeActiveResponseForCancellation()
    }
}
