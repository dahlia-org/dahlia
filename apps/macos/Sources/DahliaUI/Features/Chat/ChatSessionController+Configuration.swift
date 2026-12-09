import DahliaAI
import DahliaDomain
import DahliaFoundation
import Foundation
import Observation

package extension ChatSessionModel {
    func restoreApprovalMethod(
        _ approvalMethod: ChatApprovalMethod?,
        ifSelectionGenerationUnchangedSince selectionGeneration: UInt
    ) {
        syncedApprovalMethod = approvalMethod
        if approvalMethodSelectionGeneration == selectionGeneration {
            selectedApprovalMethod = approvalMethod ?? .autoReview
        }
        synchronizeApprovalMethodIfNeeded()
    }

    func applyEffectiveApprovalMethod(
        _ effectiveMethod: ChatApprovalMethod,
        requested requestedMethod: ChatApprovalMethod
    ) {
        syncedApprovalMethod = effectiveMethod
        if selectedApprovalMethod == requestedMethod {
            selectedApprovalMethod = effectiveMethod
        }
        clearApprovalMethodUpdateError()
        synchronizeApprovalMethodIfNeeded()
    }

    func clearApprovalMethodUpdateError() {
        if errorMessage == approvalMethodUpdateErrorMessage {
            errorMessage = nil
        }
        approvalMethodUpdateErrorMessage = nil
    }

    func synchronizeApprovalMethodIfNeeded() {
        guard !isRestoring,
              !needsRestore,
              backendThreadID != nil,
              syncedApprovalMethod != selectedApprovalMethod,
              approvalMethodUpdateTask == nil else { return }
        approvalMethodUpdateTask = Task {
            await synchronizeApprovalMethod()
        }
    }

    func synchronizeApprovalMethod() async {
        defer { approvalMethodUpdateTask = nil }
        while !Task.isCancelled,
              let backendThreadID,
              syncedApprovalMethod != selectedApprovalMethod {
            let approvalMethod = selectedApprovalMethod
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
                approvalMethodUpdateErrorMessage = message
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
            model: selectedModelID.nilIfBlank,
            effort: selectedEffort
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
        guard activeSubmissionID == submissionID, !Task.isCancelled, !isReleased else {
            throw CancellationError()
        }

        guard !isStopRequested else {
            throw CancellationError()
        }
    }

    func consumePreparingFreshSession() {
        preparingSubmission?.input.startsFreshSession = false
        preparingUserMessage?.startsFreshSession = false
    }

    func prepareFailureStateForSubmission() {
        failedSubmission = nil
    }

    func recordFailedSubmission(
        text: String?,
        images: [ChatImageAttachment] = [],
        includesCurrentContext: Bool = true,
        meetingTarget: ChatMeetingTarget? = nil
    ) {
        if text?.nilIfBlank != nil || !images.isEmpty {
            recordFailedManualSubmission(ChatManualSubmission(
                startsFreshSession: preparingSubmission?.input.startsFreshSession == true,
                text: text ?? "", images: images, includesCurrentContext: includesCurrentContext,
                meetingTarget: meetingTarget
            ))
        }
    }

    func recordFailedManualSubmission(_ submission: ChatManualSubmission) {
        lastSubmittedText = submission.text
        lastManualSubmission = submission
        let message = submission.startsFreshSession ? errorMessage ?? noticeMessage : nil
        failedSubmission = SubmissionFailure(input: submission, message: message)
        if submission.startsFreshSession { operationErrorMessage = nil }
    }

    func unsubscribeIfPossible() {
        guard isReleased,
              !isGenerating,
              !isTurnCleanupPending,
              !isLoading,
              !didUnsubscribe,
              let backendThreadID,
              let threadLeaseID
        else { return }
        didUnsubscribe = true
        self.threadLeaseID = nil
        Task {
            await service.releaseThreadLease(threadID: backendThreadID, leaseID: threadLeaseID)
        }
    }

    func ensureThreadLease(_ threadID: String) async throws {
        guard threadLeaseID == nil else { return }
        let leaseID = await service.acquireThreadLease(threadID: threadID)
        guard !isReleased else {
            await service.releaseThreadLease(threadID: threadID, leaseID: leaseID)
            throw CancellationError()
        }
        threadLeaseID = leaseID
    }

    func resolveSelections() {
        guard !models.isEmpty else { return }
        if !models.contains(where: { $0.model == selectedModelID }) {
            let request = AgentRequest(model: selectedModelID, developerInstructions: "", inputs: [], outputSchema: Data())
            selectedModelID = (try? PiRuntimeService.resolvedModel(for: request, in: models, directory: service.providerDirectory))?.model
                ?? PiRuntimeService.ownProvidersFirst(models, directory: service.providerDirectory, \.first)?.model ?? models[0].model
        }
        resolveEffort()
    }

    func resolveEffort() {
        let options = effortOptions
        guard !options.isEmpty else { return }
        if !options.contains(where: { $0.reasoningEffort == selectedEffort }) {
            selectedEffort = options.first(where: { $0.reasoningEffort == ReasoningEffortOption.defaultValue })?.reasoningEffort
                ?? models.first(where: { $0.model == selectedModelID })?.defaultReasoningEffort
                ?? options[0].reasoningEffort
        }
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
