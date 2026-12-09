import DahliaDomain
import DahliaFoundation

package extension ChatSessionModel {
    var displayTitle: String {
        displayText(title.nilIfBlank ?? L10n.newChat)
    }

    var canSend: Bool {
        !isReadOnly
            && !isRestoring
            && !needsRestore
            && isBoundToCurrentAccount
            && pendingImagePreparationCount == 0
            && (attachedImages.isEmpty || selectedModelSupportsImages)
            && attachmentValidationMessage == nil
            && hasComposerContent
    }

    var hasComposerContent: Bool {
        draft.nilIfBlank != nil || !selectedMeetingReferenceIDs.isEmpty || !selectedThreadReferences.isEmpty || !attachedImages.isEmpty
    }

    var selectedModelSupportsImages: Bool {
        models.first(where: { $0.model == selectedModelID })?.supportsImages == true
    }

    var attachmentValidationMessage: String? {
        if pendingImagePreparationCount > 0 {
            L10n.chatPreparingImages
        } else if let message = compactImageValidationMessage(text: serializedComposerText, hasImages: !attachedImages.isEmpty) {
            message
        } else if !attachedImages.isEmpty,
                  models.contains(where: { $0.model == selectedModelID }),
                  !selectedModelSupportsImages {
            L10n.chatModelDoesNotSupportImages
        } else {
            nil
        }
    }

    var hasRetryableSubmission: Bool {
        hasApprovalMethodUpdateFailure || lastSubmittedText != nil
    }

    var effortOptions: [ReasoningEffortOption] {
        guard let model = models.first(where: { $0.model == selectedModelID }) else { return [] }
        return model.supportedReasoningEfforts.isEmpty
            ? [ReasoningEffortOption(reasoningEffort: model.defaultReasoningEffort, description: "")]
            : model.supportedReasoningEfforts
    }

    var isBoundToCurrentAccount: Bool {
        accountID == AppAccount.key
    }
}
