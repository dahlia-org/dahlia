import DahliaAI
import DahliaDomain
import DahliaFoundation
import Foundation
import Observation

package extension ChatSessionController {
    func selectModel(_ modelID: String) {
        composer.selectedModelID = modelID
        persistChatModelID(modelID)
        composer.resolveEffort()
        persistChatReasoningEffort(composer.selectedEffort)
        processPendingInputIfPossible()
    }

    func selectEffort(_ effort: String) {
        composer.selectedEffort = effort
        persistChatReasoningEffort(effort)
    }

    var hasApprovalMethodUpdateFailure: Bool {
        approval.approvalMethodUpdateErrorMessage != nil
    }

    func selectApprovalMethod(_ approvalMethod: ChatApprovalMethod) {
        approval.approvalMethodSelectionGeneration &+= 1
        guard approval.selectedApprovalMethod != approvalMethod else { return }
        approval.selectedApprovalMethod = approvalMethod
        if approval.syncedApprovalMethod == approvalMethod {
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
        sendDraft(mode: turnControl.isGenerating ? deliveryMode.resolved(commandPressed: commandPressed) : deliveryMode)
    }

    func sendDraft(mode: ChatDeliveryMode) {
        guard canSend else { return }
        if canStartFreshSession, composer.draft.trimmingCharacters(in: .whitespacesAndNewlines) == "/" + Self.clearCommand.name {
            armFreshSession()
            return
        }
        let draftSnapshot = composer.draft
        let referenceIDsSnapshot = composer.selectedMeetingReferenceIDs
        let imagesSnapshot = composer.attachedImages
        let composerSnapshot = ChatComposerSnapshot(
            draft: draftSnapshot,
            referenceIDs: referenceIDsSnapshot,
            images: imagesSnapshot,
            threadReferences: composer.selectedThreadReferences
        )
        let text = composer.serializedComposerText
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
        let shouldEnqueue = turnControl.isGenerating || turnControl.isTurnCleanupPending
            || turnControl.failedSubmission?.input.startsFreshSession == true
            || turnControl.pendingManualInputs.contains(where: \.startsFreshSession)
            || (errorMessage == nil && !turnControl.pendingManualInputs.isEmpty)
        if shouldEnqueue, let composerSnapshot = submission.composerSnapshot {
            let isDuplicate = (turnControl.activeSteeringManualSubmission?.clearsComposerOnDelivery == true
                && turnControl.activeSteeringManualSubmission?.composerSnapshot == composerSnapshot)
                || turnControl.pendingManualInputs.contains(where: { $0.clearsComposerOnDelivery && $0.composerSnapshot == composerSnapshot })
            guard !isDuplicate else { return }
        }
        if reportsUsage {
            usageTelemetryReporter(.aiChatPromptSubmitted)
        }
        var submission = submission
        submission.startsFreshSession = composer.startsFreshSession
        composer.startsFreshSession = false
        turnControl.isQueuePaused = false
        if shouldEnqueue {
            enqueueManualInput(submission)
            return
        }
        submitManualSubmission(submission)
    }

    var canDispatchPendingInputs: Bool {
        errorMessage == nil && turnControl.failedSubmission?.input.startsFreshSession != true
    }

    var canSkipFailedSubmission: Bool {
        isBoundToCurrentAccount && !turnControl.isReleased && !turnControl.isRestoring && !turnControl.needsRestore && !turnControl
            .isGenerating && !turnControl.isTurnCleanupPending
            && turnControl.failedSubmission != nil && !turnControl.pendingManualInputs.isEmpty && errorMessage != nil
            && errorMessage != approval.approvalMethodUpdateErrorMessage
    }

    func skipFailedSubmissionAndResumeQueue() {
        guard canSkipFailedSubmission else { return }
        if turnControl.failedSubmission?.input.startsFreshSession == true {
            turnControl.pendingManualInputs[0].startsFreshSession = true
        }
        turnControl.failedSubmission = nil
        errorMessage = nil
        resumeQueue()
    }

    func retry() {
        guard !turnControl.isReauthenticating else { return }
        if let approvalMethodUpdateErrorMessage = approval.approvalMethodUpdateErrorMessage,
           errorMessage == approvalMethodUpdateErrorMessage {
            clearApprovalMethodUpdateError()
            synchronizeApprovalMethodIfNeeded()
            return
        }
        if let submission = turnControl.failedSubmission?.input ?? turnControl.lastManualSubmission {
            retryManualSubmission(submission)
        } else if !turnControl.pendingManualInputs.isEmpty {
            errorMessage = nil
            resumeQueue()
        }
    }

    func respondToApproval(id: String, decision: ChatApprovalDecision) {
        guard approval.respondingApprovalID == nil,
              approval.approvalDecisionReadyID == id,
              let request = approval.pendingApprovals.first(where: { $0.id == id }),
              request.actions.contains(where: { $0.decision == decision })
              || request.rejectionDecision == decision,
              let activeTurnHandleID = turnControl.activeTurnHandleID else { return }
        approval.respondingApprovalID = id
        Task {
            do {
                try await service.decideApproval(
                    turnID: activeTurnHandleID,
                    id: id,
                    decision: decision
                )
            } catch PiRuntimeError.approvalNoLongerPending {
                approval.resolvePendingApproval(id)
            } catch {
                errorMessage = error.localizedDescription
                if approval.respondingApprovalID == id {
                    approval.respondingApprovalID = nil
                }
            }
        }
    }

    func respondToUserInput(id: String, answer: String) {
        guard approval.respondingUserInputID == nil,
              approval.pendingUserInput?.id == id,
              answer.nilIfBlank != nil,
              let activeTurnHandleID = turnControl.activeTurnHandleID else { return }
        approval.respondingUserInputID = id
        Task {
            do {
                try await service.respondToUserInput(
                    turnID: activeTurnHandleID,
                    id: id,
                    answer: answer
                )
            } catch PiRuntimeError.approvalNoLongerPending {
                approval.resolvePendingUserInput(id)
            } catch {
                errorMessage = error.localizedDescription
                if approval.respondingUserInputID == id {
                    approval.respondingUserInputID = nil
                }
            }
        }
    }

    func stop() {
        turnControl.isQueuePaused = true
        guard turnControl.isGenerating, !turnControl.isStopRequested else { return }
        turnControl.isStopRequested = true
        let approvals = approval.pendingApprovals
        let activeTask = turnControl.turnTask
        let localTurnID = turnControl.activeTurnHandleID
        let mustDrainActiveTask = localTurnID != nil || turnControl.isRequestingTurnHandle
        let submissionID = turnControl.activeSubmissionID
        turnControl.isTurnCleanupPending = true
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
                turnControl.isTurnCleanupPending = false
                finishGeneration(submissionID: submissionID)
                return
            }
            await activeTask?.value
            approval.pendingApprovals.removeAll()
            turnControl.isTurnCleanupPending = false
            unsubscribeIfPossible()
            processPendingInputIfPossible()
            notifyGenerationCompletionIfIdle()
        }
        finalizeActiveResponseForCancellation()
    }
}
