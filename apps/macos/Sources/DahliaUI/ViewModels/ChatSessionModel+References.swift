import DahliaAI
import DahliaDomain
import DahliaFoundation
import Foundation
import Observation

package extension ChatSessionModel {
    func updateAvailableMeetings(
        _ references: [ChatMeetingReference],
        catalogWorkspaceID: UUID?,
        isCatalogLoaded: Bool = true
    ) {
        guard isBoundToCurrentAccount, let workspaceID = contextWorkspaceID, catalogWorkspaceID == workspaceID else { return }
        availableMeetingReferences = references
        for reference in references {
            referenceWorkspaceIDs[reference.id] = workspaceID
            meetingNamesByID[reference.id] = reference.name
            meetingReferencesByID[reference.id] = reference
        }
        guard isCatalogLoaded else { return }
        let availableIDs = Set(references.map(\.id))
        selectedMeetingReferenceIDs.removeAll { referenceWorkspaceIDs[$0] == workspaceID && !availableIDs.contains($0) }
    }

    func addMeetingReference(_ reference: ChatMeetingReference) {
        guard !selectedMeetingReferenceIDs.contains(reference.id) else { return }
        selectedMeetingReferenceIDs.append(reference.id)
        referenceWorkspaceIDs[reference.id] = contextWorkspaceID
        meetingNamesByID[reference.id] = reference.name
        meetingReferencesByID[reference.id] = reference
    }

    func removeMeetingReference(id: UUID) {
        selectedMeetingReferenceIDs.removeAll { $0 == id }
    }

    func meetingDisplayName(for id: UUID) -> String {
        meetingNamesByID[id] ?? L10n.meetingUnavailable
    }

    func displayText(_ text: String) -> String {
        ChatMeetingReference.displayText(for: text, namesByID: meetingNamesByID)
    }
}
