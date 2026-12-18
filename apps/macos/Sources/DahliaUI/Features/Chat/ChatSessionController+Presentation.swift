import DahliaDomain
import DahliaFoundation

package extension ChatSessionController {
    var displayTitle: String {
        composer.displayText(title.nilIfBlank ?? L10n.newChat)
    }

    var canSend: Bool {
        !isReadOnly
            && !turnControl.isRestoring
            && !turnControl.needsRestore
            && isBoundToCurrentAccount
            && composer.pendingImagePreparationCount == 0
            && (composer.attachedImages.isEmpty || composer.selectedModelSupportsImages)
            && attachmentValidationMessage == nil
            && composer.hasComposerContent
    }

    var attachmentValidationMessage: String? {
        if composer.pendingImagePreparationCount > 0 {
            L10n.chatPreparingImages
        } else if let message = compactImageValidationMessage(text: composer.serializedComposerText, hasImages: !composer.attachedImages.isEmpty) {
            message
        } else if !composer.attachedImages.isEmpty,
                  composer.models.contains(where: { $0.model == composer.selectedModelID }),
                  !composer.selectedModelSupportsImages {
            L10n.chatModelDoesNotSupportImages
        } else {
            nil
        }
    }

    var hasRetryableSubmission: Bool {
        hasApprovalMethodUpdateFailure || turnControl.failedSubmission != nil || turnControl.lastSubmittedText != nil
            || !turnControl.pendingManualInputs.isEmpty
    }

    var isBoundToCurrentAccount: Bool {
        accountID == AppAccount.key
    }
}
