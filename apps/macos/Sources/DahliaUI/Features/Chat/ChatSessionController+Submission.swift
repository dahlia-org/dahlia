import DahliaAI
import DahliaDomain
import DahliaFoundation
import Foundation

package extension ChatSessionController {
    func acceptedImageCandidates<Item>(from items: [Item]) -> [Item] {
        let availableSlots = max(
            0,
            Self.maximumAttachedImages - composer.attachedImages.count - composer.pendingImagePreparationCount
        )
        let acceptedItems = Array(items.prefix(availableSlots))
        if acceptedItems.count < items.count {
            turnControl.noticeMessage = L10n.chatImageLimitReached(Self.maximumAttachedImages)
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
              !turnControl.isRestoring,
              !turnControl.needsRestore,
              !turnControl.isGenerating,
              !turnControl.isTurnCleanupPending,
              text.nilIfBlank != nil || !images.isEmpty else { return }
        if let message = compactImageValidationMessage(text: text, hasImages: !images.isEmpty) {
            turnControl.noticeMessage = message
            return
        }
        guard images.isEmpty || composer.models.isEmpty || composer.selectedModelSupportsImages else {
            turnControl.noticeMessage = L10n.chatModelDoesNotSupportImages
            return
        }
        prepareFailureStateForSubmission()
        let input = queuedSubmission ?? ChatManualSubmission(
            startsFreshSession: freshSession ?? composer.startsFreshSession, text: text, images: images,
            composerSnapshot: composerSnapshot, includesCurrentContext: includesCurrentContext,
            meetingTarget: meetingTarget
        )
        turnControl.preparingSubmission = (input: input, fromQueue: queuedSubmission != nil)
        turnControl.isGenerating = true
        turnControl.isPreparingTurn = true
        turnControl.isAwaitingTurnOutput = false
        turnControl.preparingManualComposerSnapshot = composerSnapshot
        timeline.preparingUserMessage = ChatMessage(role: .user, text: text, images: images, timestamp: .now)
        timeline.preparingUserMessage?.startsFreshSession = input.startsFreshSession
        if freshSession == nil { composer.startsFreshSession = false }
        composer.clearComposer(ifMatching: composerSnapshot)
        errorMessage = nil
        let submissionID = UUID.v7()
        turnControl.activeSubmissionID = submissionID
        let approvalMethod = approval.selectedApprovalMethod

        turnControl.turnTask = Task { [weak self] in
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
            guard turnControl.activeSubmissionID == submissionID else { return }
            errorMessage = error.localizedDescription
            recordFailedSubmission(
                text: text,
                images: images,
                includesCurrentContext: includesCurrentContext,
                meetingTarget: meetingTarget
            )
            return
        }
        guard !turnControl.isReleased, isBoundToCurrentAccount else { return }
        timeline.preparingUserMessage?.context = context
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
        turnControl.lastSubmittedText = submission.text
        turnControl.lastManualSubmission = submission
        var queued = submission
        if submission.deliveryMode == .queue || submission.text.hasPrefix("/") || submission.startsFreshSession {
            composer.clearComposer(ifMatching: submission.composerSnapshot)
            queued.clearsComposerOnDelivery = false
        }
        turnControl.pendingManualInputs.append(queued)
        processPendingInputIfPossible()
    }

    func retryManualSubmission(_ submission: ChatManualSubmission) {
        let currentText = composer.serializedComposerText
        let composerSnapshot: ChatComposerSnapshot? = if currentText == submission.text,
                                                         composer.attachedImages == submission.images {
            ChatComposerSnapshot(
                draft: composer.draft,
                referenceIDs: composer.selectedMeetingReferenceIDs,
                images: composer.attachedImages,
                threadReferences: composer.selectedThreadReferences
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
