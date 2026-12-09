import DahliaAI
import DahliaDomain
import DahliaFoundation
import Foundation

package extension ChatSessionController {
    func resumeQueue() {
        guard isBoundToCurrentAccount, !turnControl.isReleased, canDispatchPendingInputs else { return }
        turnControl.isQueuePaused = false
        processPendingInputIfPossible()
    }

    /// Priority changes stay within a session, including while the queue is paused.
    func canPromotePendingInput(_ input: ChatManualSubmission) -> Bool {
        guard let index = turnControl.pendingManualInputs.firstIndex(where: { $0.id == input.id }) else { return false }
        return index == 0 || !turnControl.pendingManualInputs[...index].contains(where: \.startsFreshSession)
    }

    func canSendPendingInput(_ input: ChatManualSubmission) -> Bool {
        isBoundToCurrentAccount && !turnControl.isReleased && !turnControl.isRestoring && !turnControl.needsRestore
            && canDispatchPendingInputs && composer.editingPendingInputID == nil && !turnControl.isTurnCleanupPending
            && canPromotePendingInput(input)
            &&
            (!turnControl.isGenerating || !turnControl.isPreparingTurn && !input.text.hasPrefix("/") && !composer.startsFreshSession && !input
                .startsFreshSession)
            && (input.images.isEmpty || composer.selectedModelSupportsImages)
            && compactImageValidationMessage(text: input.text, hasImages: !input.images.isEmpty) == nil
    }

    func sendPendingInputNow(id: UUID) {
        guard let index = turnControl.pendingManualInputs.firstIndex(where: { $0.id == id }),
              canSendPendingInput(turnControl.pendingManualInputs[index]) else { return }
        var input = turnControl.pendingManualInputs.remove(at: index)
        input.deliveryMode = .steer
        turnControl.pendingManualInputs.insert(input, at: 0)
        resumeQueue()
    }

    func removePendingInput(id: UUID) {
        turnControl.pendingManualInputs.removeAll { $0.id == id }
        if composer.editingPendingInputID == id { clearPendingInputEdit() }
        processPendingInputIfPossible()
        notifyGenerationCompletionIfIdle()
    }

    func beginEditingPendingInput(id: UUID) {
        guard composer.editingPendingInputID == nil,
              let input = turnControl.pendingManualInputs.first(where: { $0.id == id }) else { return }
        composer.pendingInputEditDraft = input.composerSnapshot?.draft ?? input.text
        composer.pendingInputEditImages = input.images
        composer.editingPendingInputID = id
    }

    func cancelEditingPendingInput() {
        clearPendingInputEdit()
        processPendingInputIfPossible()
    }

    private func clearPendingInputEdit() {
        composer.editingPendingInputID = nil
        composer.pendingInputEditDraft = ""
        composer.pendingInputEditImages = []
    }

    func savePendingInput(id: UUID, draft: String, images: [ChatImageAttachment]) {
        guard composer.editingPendingInputID == id,
              let index = turnControl.pendingManualInputs.firstIndex(where: { $0.id == id }) else { return }
        let previous = turnControl.pendingManualInputs[index]
        let snapshot = ChatComposerSnapshot(
            draft: draft,
            referenceIDs: previous.composerSnapshot?.referenceIDs ?? [],
            images: images,
            threadReferences: previous.composerSnapshot?.threadReferences ?? []
        )
        let text = ChatMeetingReference.serializedText(referenceIDs: snapshot.referenceIDs, draft: draft)
        let references = snapshot.threadReferenceIDs.map { "thread:" + $0 }.joined(separator: " ")
        let blocks = draft.hasPrefix("/") ? [text, references] : [references, text]
        let serialized = blocks.filter { !$0.isEmpty }.joined(separator: " ")
        guard serialized.nilIfBlank != nil || !images.isEmpty else { return }
        turnControl.pendingManualInputs[index] = ChatManualSubmission(
            id: id,
            deliveryMode: previous.deliveryMode,
            startsFreshSession: previous.startsFreshSession,
            text: serialized,
            images: images,
            composerSnapshot: snapshot,
            includesCurrentContext: !draft.hasPrefix("/")
        )
        turnControl.pendingManualInputs[index].clearsComposerOnDelivery = false
        cancelEditingPendingInput()
    }
}
