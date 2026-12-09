import DahliaAI
import DahliaDomain
import DahliaFoundation
import Foundation

package extension ChatSessionModel {
    func resumeQueue() {
        guard isBoundToCurrentAccount, !isReleased, canDispatchPendingInputs else { return }
        isQueuePaused = false
        processPendingInputIfPossible()
    }

    /// Priority changes stay within a session, including while the queue is paused.
    func canPromotePendingInput(_ input: ChatManualSubmission) -> Bool {
        guard let index = pendingManualInputs.firstIndex(where: { $0.id == input.id }) else { return false }
        return index == 0 || !pendingManualInputs[...index].contains(where: \.startsFreshSession)
    }

    func canSendPendingInput(_ input: ChatManualSubmission) -> Bool {
        isBoundToCurrentAccount && !isReleased && !isRestoring && !needsRestore
            && canDispatchPendingInputs && editingPendingInputID == nil && !isTurnCleanupPending
            && canPromotePendingInput(input)
            && (!isGenerating || !isPreparingTurn && !input.text.hasPrefix("/") && !startsFreshSession && !input.startsFreshSession)
            && (input.images.isEmpty || selectedModelSupportsImages)
            && compactImageValidationMessage(text: input.text, hasImages: !input.images.isEmpty) == nil
    }

    func sendPendingInputNow(id: UUID) {
        guard let index = pendingManualInputs.firstIndex(where: { $0.id == id }),
              canSendPendingInput(pendingManualInputs[index]) else { return }
        var input = pendingManualInputs.remove(at: index)
        input.deliveryMode = .steer
        pendingManualInputs.insert(input, at: 0)
        resumeQueue()
    }

    func removePendingInput(id: UUID) {
        pendingManualInputs.removeAll { $0.id == id }
        if editingPendingInputID == id { clearPendingInputEdit() }
        processPendingInputIfPossible()
        notifyGenerationCompletionIfIdle()
    }

    func beginEditingPendingInput(id: UUID) {
        guard editingPendingInputID == nil,
              let input = pendingManualInputs.first(where: { $0.id == id }) else { return }
        pendingInputEditDraft = input.composerSnapshot?.draft ?? input.text
        pendingInputEditImages = input.images
        editingPendingInputID = id
    }

    func cancelEditingPendingInput() {
        clearPendingInputEdit()
        processPendingInputIfPossible()
    }

    private func clearPendingInputEdit() {
        editingPendingInputID = nil
        pendingInputEditDraft = ""
        pendingInputEditImages = []
    }

    func savePendingInput(id: UUID, draft: String, images: [ChatImageAttachment]) {
        guard editingPendingInputID == id,
              let index = pendingManualInputs.firstIndex(where: { $0.id == id }) else { return }
        let previous = pendingManualInputs[index]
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
        pendingManualInputs[index] = ChatManualSubmission(
            id: id,
            deliveryMode: previous.deliveryMode,
            startsFreshSession: previous.startsFreshSession,
            text: serialized,
            images: images,
            composerSnapshot: snapshot,
            includesCurrentContext: !draft.hasPrefix("/")
        )
        pendingManualInputs[index].clearsComposerOnDelivery = false
        cancelEditingPendingInput()
    }
}
