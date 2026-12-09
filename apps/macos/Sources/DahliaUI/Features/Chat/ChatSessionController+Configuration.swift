import DahliaAI
import DahliaDomain
import DahliaFoundation
import Foundation
import Observation

package extension ChatSessionController {
    func restoreApprovalMethod(
        _ approvalMethod: ChatApprovalMethod?,
        ifSelectionGenerationUnchangedSince selectionGeneration: UInt
    ) {
        approval.syncedApprovalMethod = approvalMethod
        if approval.approvalMethodSelectionGeneration == selectionGeneration {
            approval.selectedApprovalMethod = approvalMethod ?? .autoReview
        }
        synchronizeApprovalMethodIfNeeded()
    }

    func applyEffectiveApprovalMethod(
        _ effectiveMethod: ChatApprovalMethod,
        requested requestedMethod: ChatApprovalMethod
    ) {
        approval.syncedApprovalMethod = effectiveMethod
        if approval.selectedApprovalMethod == requestedMethod {
            approval.selectedApprovalMethod = effectiveMethod
        }
        clearApprovalMethodUpdateError()
        synchronizeApprovalMethodIfNeeded()
    }

    func clearApprovalMethodUpdateError() {
        if errorMessage == approval.approvalMethodUpdateErrorMessage {
            errorMessage = nil
        }
        approval.approvalMethodUpdateErrorMessage = nil
    }

    func synchronizeApprovalMethodIfNeeded() {
        guard !turnControl.isRestoring,
              !turnControl.needsRestore,
              backendThreadID != nil,
              approval.syncedApprovalMethod != approval.selectedApprovalMethod,
              approval.approvalMethodUpdateTask == nil else { return }
        approval.approvalMethodUpdateTask = Task {
            await synchronizeApprovalMethod()
        }
    }

    func synchronizeApprovalMethod() async {
        defer { approval.approvalMethodUpdateTask = nil }
        while !Task.isCancelled,
              let backendThreadID,
              approval.syncedApprovalMethod != approval.selectedApprovalMethod {
            let approvalMethod = approval.selectedApprovalMethod
            do {
                let effectiveMethod = try await service.updateApprovalMethod(
                    threadID: backendThreadID,
                    approvalMethod: approvalMethod
                )
                applyEffectiveApprovalMethod(effectiveMethod, requested: approvalMethod)
            } catch is CancellationError {
                return
            } catch {
                let message = L10n.chatApprovalUpdateFailed(error.localizedDescription)
                approval.approvalMethodUpdateErrorMessage = message
                errorMessage = message
                return
            }
        }
    }

    func ensureBackendThread(
        text: String?,
        images: [ChatImageAttachment],
        submissionID: UUID
    ) async throws -> String {
        if let backendThreadID {
            return backendThreadID
        }
        guard isBoundToCurrentAccount else {
            throw PiRuntimeError.invalidProtocolResponse
        }
        let thread = try await service.startThread(
            model: composer.selectedModelID.nilIfBlank,
            effort: composer.selectedEffort
        )
        try ensureSubmissionCanContinue(submissionID)
        apply(thread, preservingPendingMessages: true)
        let threadTitle = if let text = text?.nilIfBlank {
            text
        } else if images.isEmpty {
            L10n.newChat
        } else {
            L10n.chatImage
        }
        title = threadTitle
        await service.setThreadName(threadID: thread.id, name: threadTitle)
        try ensureSubmissionCanContinue(submissionID)
        didStartBackendThread = true
        threadDidStartHandler?()
        return thread.id
    }

    func ensureSubmissionCanContinue(_ submissionID: UUID) throws {
        guard turnControl.activeSubmissionID == submissionID, !Task.isCancelled, !turnControl.isReleased else {
            throw CancellationError()
        }

        guard !turnControl.isStopRequested else {
            throw CancellationError()
        }
    }

    func consumePreparingFreshSession() {
        turnControl.preparingSubmission?.input.startsFreshSession = false
        timeline.preparingUserMessage?.startsFreshSession = false
    }

    func prepareFailureStateForSubmission() {
        turnControl.failedSubmission = nil
    }

    func recordFailedSubmission(
        text: String?,
        images: [ChatImageAttachment] = [],
        includesCurrentContext: Bool = true,
        meetingTarget: ChatMeetingTarget? = nil
    ) {
        if text?.nilIfBlank != nil || !images.isEmpty {
            recordFailedManualSubmission(ChatManualSubmission(
                startsFreshSession: turnControl.preparingSubmission?.input.startsFreshSession == true,
                text: text ?? "", images: images, includesCurrentContext: includesCurrentContext,
                meetingTarget: meetingTarget
            ))
        }
    }

    func recordFailedManualSubmission(_ submission: ChatManualSubmission) {
        turnControl.lastSubmittedText = submission.text
        turnControl.lastManualSubmission = submission
        let message = submission.startsFreshSession ? errorMessage ?? turnControl.noticeMessage : nil
        turnControl.failedSubmission = ChatTurnControlState.SubmissionFailure(input: submission, message: message)
        if submission.startsFreshSession { turnControl.operationErrorMessage = nil }
    }

    func unsubscribeIfPossible() {
        guard turnControl.isReleased,
              !turnControl.isGenerating,
              !turnControl.isTurnCleanupPending,
              !composer.isLoading,
              !turnControl.didUnsubscribe,
              let backendThreadID,
              let threadLeaseID = turnControl.threadLeaseID
        else { return }
        turnControl.didUnsubscribe = true
        self.turnControl.threadLeaseID = nil
        Task {
            await service.releaseThreadLease(threadID: backendThreadID, leaseID: threadLeaseID)
        }
    }

    func ensureThreadLease(_ threadID: String) async throws {
        guard turnControl.threadLeaseID == nil else { return }
        let leaseID = await service.acquireThreadLease(threadID: threadID)
        guard !turnControl.isReleased else {
            await service.releaseThreadLease(threadID: threadID, leaseID: leaseID)
            throw CancellationError()
        }
        turnControl.threadLeaseID = leaseID
    }

    func resolveSelections() {
        guard !composer.models.isEmpty else { return }
        if !composer.models.contains(where: { $0.model == composer.selectedModelID }) {
            let request = AgentRequest(model: composer.selectedModelID, developerInstructions: "", inputs: [], outputSchema: Data())
            composer.selectedModelID = (try? PiRuntimeService.resolvedModel(for: request, in: composer.models, directory: service.providerDirectory))?
                .model
                ?? PiRuntimeService.ownProvidersFirst(composer.models, directory: service.providerDirectory, \.first)?.model ?? composer.models[0]
                .model
        }
        composer.resolveEffort()
    }

    func persistChatModelID(_ modelID: String) {
        if usesWorkspaceSettings {
            workspaceSettings.chatModelID = modelID
        } else {
            settings.chatModelID = modelID
        }
    }

    func persistChatReasoningEffort(_ effort: String) {
        if usesWorkspaceSettings {
            workspaceSettings.chatReasoningEffort = effort
        } else {
            settings.chatReasoningEffort = effort
        }
    }

    var usesWorkspaceSettings: Bool {
        workspaceSettings.workspaceID == contextWorkspaceID
    }
}
