import DahliaAI
import DahliaDomain
import DahliaFoundation
import Foundation

package extension ChatSessionModel {
    func acceptedImageCandidates<Item>(from items: [Item]) -> [Item] {
        let availableSlots = max(
            0,
            Self.maximumAttachedImages - attachedImages.count - pendingImagePreparationCount
        )
        let acceptedItems = Array(items.prefix(availableSlots))
        if acceptedItems.count < items.count {
            noticeMessage = L10n.chatImageLimitReached(Self.maximumAttachedImages)
        }
        return acceptedItems
    }

    func makeAgentInputs(
        text: String?,
        context: ChatContext?,
        images: [ChatImageAttachment]
    ) -> [AgentInput] {
        let textInputs = ChatPromptCodec.encodeTextBlocks(text: text ?? "", context: context).map(AgentInput.text)
        return textInputs + images.map { .imageDataURI($0.dataURI) }
    }

    func submit(
        _ text: String,
        images: [ChatImageAttachment] = [],
        composerSnapshot: ChatComposerSnapshot? = nil,
        includesCurrentContext: Bool = true,
        meetingTarget: ChatMeetingTarget? = nil,
        startsFreshSession freshSession: Bool? = nil,
        queuedSubmission: ChatManualSubmission? = nil
    ) {
        guard isBoundToCurrentAccount,
              !isRestoring,
              !needsRestore,
              !isGenerating,
              !isTurnCleanupPending,
              text.nilIfBlank != nil || !images.isEmpty else { return }
        if let message = compactImageValidationMessage(text: text, hasImages: !images.isEmpty) {
            noticeMessage = message
            return
        }
        guard images.isEmpty || models.isEmpty || selectedModelSupportsImages else {
            noticeMessage = L10n.chatModelDoesNotSupportImages
            return
        }
        prepareFailureStateForSubmission()
        let input = queuedSubmission ?? ChatManualSubmission(
            startsFreshSession: freshSession ?? startsFreshSession, text: text, images: images,
            composerSnapshot: composerSnapshot, includesCurrentContext: includesCurrentContext,
            meetingTarget: meetingTarget
        )
        preparingSubmission = (input: input, fromQueue: queuedSubmission != nil)
        isGenerating = true
        isPreparingTurn = true
        isAwaitingTurnOutput = false
        preparingManualComposerSnapshot = composerSnapshot
        preparingUserMessage = ChatMessage(role: .user, text: text, images: images, timestamp: .now)
        preparingUserMessage?.startsFreshSession = input.startsFreshSession
        if freshSession == nil { startsFreshSession = false }
        clearComposer(ifMatching: composerSnapshot)
        errorMessage = nil
        let submissionID = UUID.v7()
        activeSubmissionID = submissionID
        let approvalMethod = selectedApprovalMethod

        turnTask = Task { [weak self] in
            await self?.resolveContextAndRunTurn(
                text: text,
                images: images,
                includesCurrentContext: includesCurrentContext,
                meetingTarget: input.meetingTarget,
                approvalMethod: approvalMethod,
                submissionID: submissionID
            )
        }
    }

    func submitManualSubmission(_ submission: ChatManualSubmission, fromQueue: Bool = false) {
        submit(
            submission.text,
            images: submission.images,
            composerSnapshot: submission.clearsComposerOnDelivery ? submission.composerSnapshot : nil,
            includesCurrentContext: submission.includesCurrentContext,
            meetingTarget: submission.meetingTarget,
            startsFreshSession: submission.startsFreshSession,
            queuedSubmission: fromQueue ? submission : nil
        )

    }

    func resolveContextAndRunTurn(
        text: String,
        images: [ChatImageAttachment],
        includesCurrentContext: Bool,
        meetingTarget: ChatMeetingTarget?,
        approvalMethod: ChatApprovalMethod,
        submissionID: UUID
    ) async {
        defer {
            finishGeneration(submissionID: submissionID)
        }
        let context: ChatContext?
        do {
            if let meetingTarget {
                context = try await ChatContextProvider.meetingContext(for: meetingTarget)
            } else {
                context = try await resolveContext(if: includesCurrentContext)
            }
            try ensureSubmissionCanContinue(submissionID)
        } catch is CancellationError {
            return
        } catch {
            guard activeSubmissionID == submissionID else { return }
            errorMessage = error.localizedDescription
            recordFailedSubmission(
                text: text,
                images: images,
                includesCurrentContext: includesCurrentContext,
                meetingTarget: meetingTarget
            )
            return
        }
        guard !isReleased, isBoundToCurrentAccount else { return }
        preparingUserMessage?.context = context
        let responseID = "pending-\(UUID.v7().uuidString)"

        _ = await runTurn(
            text: text,
            images: images,
            context: context,
            includesCurrentContext: includesCurrentContext,
            meetingTarget: meetingTarget,
            responseID: responseID,
            approvalMethod: approvalMethod,
            submissionID: submissionID
        )
    }

    func enqueueManualInput(_ submission: ChatManualSubmission) {
        lastSubmittedText = submission.text
        lastManualSubmission = submission
        var queued = submission
        if submission.deliveryMode == .queue || submission.text.hasPrefix("/") || submission.startsFreshSession {
            clearComposer(ifMatching: submission.composerSnapshot)
            queued.clearsComposerOnDelivery = false
        }
        pendingManualInputs.append(queued)
        processPendingInputIfPossible()
    }

    var serializedComposerText: String {
        let text = ChatMeetingReference.serializedText(referenceIDs: selectedMeetingReferenceIDs, draft: draft)
        let references = selectedThreadReferences.map { "thread:" + $0.id }.joined(separator: " ")
        guard !references.isEmpty else { return text }
        return draft.hasPrefix("/") ? [text, references].joined(separator: " ") : [references, text].filter { !$0.isEmpty }.joined(separator: " ")
    }

    func clearComposer(ifMatching snapshot: ChatComposerSnapshot?) {
        guard let snapshot else { return }
        if draft == snapshot.draft {
            draft = ""
        }
        if selectedMeetingReferenceIDs == snapshot.referenceIDs {
            selectedMeetingReferenceIDs = []
        }
        if selectedThreadReferences.map(\.id) == snapshot.threadReferenceIDs {
            selectedThreadReferences = []
        }
        if attachedImages == snapshot.images {
            attachedImages = []
        }
    }

    func retryManualSubmission(_ submission: ChatManualSubmission) {
        let currentText = serializedComposerText
        let composerSnapshot: ChatComposerSnapshot? = if currentText == submission.text,
                                                         attachedImages == submission.images {
            ChatComposerSnapshot(
                draft: draft,
                referenceIDs: selectedMeetingReferenceIDs,
                images: attachedImages,
                threadReferences: selectedThreadReferences
            )
        } else {
            nil
        }
        submitManualSubmission(ChatManualSubmission(
            startsFreshSession: submission.startsFreshSession,
            text: submission.text,
            images: submission.images,
            composerSnapshot: composerSnapshot,
            includesCurrentContext: submission.includesCurrentContext,
            meetingTarget: submission.meetingTarget
        ))
    }

    func resolveContext(if isRequired: Bool) async throws -> ChatContext? {
        guard isRequired else { return nil }
        guard let workspaceID = contextWorkspaceID else { return nil }
        return try await contextProvider.currentContext(workspaceID: workspaceID)
    }

    func compactImageValidationMessage(text: String, hasImages: Bool) -> String? {
        guard hasImages, ChatSessionEngine.compactInstructions([.text(text)]) != nil else { return nil }
        return L10n.chatCompactDoesNotSupportImages
    }

    static let maximumAttachedImages = ChatImageAttachment.maximumAttachmentCount
}
