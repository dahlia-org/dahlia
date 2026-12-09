import DahliaAI
import DahliaDomain
import DahliaFoundation
import Foundation
import Observation

@MainActor
@Observable
package final class ChatComposerState {
    package var draft = ""

    package var startsFreshSession = false

    package var selectedModelID = ""

    package var selectedEffort = ""

    package var models: [AIModel] = []

    package var isLoading = false

    package var modelPreparationErrorMessage: String?

    package var attachedImages: [ChatImageAttachment] = []

    package var pendingImagePreparationCount = 0

    package var availableMeetingReferences: [ChatMeetingReference] = []

    package var selectedMeetingReferenceIDs: [UUID] = []

    package var selectedThreadReferences: [ChatThreadSummary] = []

    package var meetingNamesByID: [UUID: String] = [:]

    package var meetingReferencesByID: [UUID: ChatMeetingReference] = [:]

    @ObservationIgnored var referenceWorkspaceIDs: [UUID: UUID] = [:]

    @ObservationIgnored var preparedModelsGeneration: Int?

    package var editingPendingInputID: UUID?

    package var pendingInputEditDraft = ""

    package var pendingInputEditImages: [ChatImageAttachment] = []

    package init() {}

    package var hasComposerContent: Bool {
        draft.nilIfBlank != nil || !selectedMeetingReferenceIDs.isEmpty || !selectedThreadReferences.isEmpty || !attachedImages.isEmpty
    }

    package var selectedModelSupportsImages: Bool {
        models.first(where: { $0.model == selectedModelID })?.supportsImages == true
    }

    package var effortOptions: [ReasoningEffortOption] {
        guard let model = models.first(where: { $0.model == selectedModelID }) else { return [] }
        return model.supportedReasoningEfforts.isEmpty
            ? [ReasoningEffortOption(reasoningEffort: model.defaultReasoningEffort, description: "")]
            : model.supportedReasoningEfforts
    }

    package var serializedComposerText: String {
        let text = ChatMeetingReference.serializedText(referenceIDs: selectedMeetingReferenceIDs, draft: draft)
        let references = selectedThreadReferences.map { "thread:" + $0.id }.joined(separator: " ")
        guard !references.isEmpty else { return text }
        return draft.hasPrefix("/") ? [text, references].joined(separator: " ") : [references, text].filter { !$0.isEmpty }.joined(separator: " ")
    }

    package func clearComposer(ifMatching snapshot: ChatComposerSnapshot?) {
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

    package func removeMeetingReference(id: UUID) {
        selectedMeetingReferenceIDs.removeAll { $0 == id }
    }

    package func meetingDisplayName(for id: UUID) -> String {
        meetingNamesByID[id] ?? L10n.meetingUnavailable
    }

    package func displayText(_ text: String) -> String {
        ChatMeetingReference.displayText(for: text, namesByID: meetingNamesByID)
    }

    package func resolveEffort() {
        let options = effortOptions
        guard !options.isEmpty else { return }
        if !options.contains(where: { $0.reasoningEffort == selectedEffort }) {
            selectedEffort = options.first(where: { $0.reasoningEffort == ReasoningEffortOption.defaultValue })?.reasoningEffort
                ?? models.first(where: { $0.model == selectedModelID })?.defaultReasoningEffort
                ?? options[0].reasoningEffort
        }
    }
}
