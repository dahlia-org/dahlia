import DahliaAI
import DahliaDomain
import DahliaFoundation
import Foundation
import Observation

package extension ChatSessionController {
    func updateAvailableMeetings(
        _ references: [ChatMeetingReference],
        catalogWorkspaceID: UUID?,
        isCatalogLoaded: Bool = true
    ) {
        guard isBoundToCurrentAccount, let workspaceID = contextWorkspaceID, catalogWorkspaceID == workspaceID else { return }
        composer.availableMeetingReferences = references
        for reference in references {
            composer.referenceWorkspaceIDs[reference.id] = workspaceID
            composer.meetingNamesByID[reference.id] = reference.name
            composer.meetingReferencesByID[reference.id] = reference
        }
        guard isCatalogLoaded else { return }
        let availableIDs = Set(references.map(\.id))
        composer.selectedMeetingReferenceIDs.removeAll { composer.referenceWorkspaceIDs[$0] == workspaceID && !availableIDs.contains($0) }
    }

    func addMeetingReference(_ reference: ChatMeetingReference) {
        guard !composer.selectedMeetingReferenceIDs.contains(reference.id) else { return }
        composer.selectedMeetingReferenceIDs.append(reference.id)
        composer.referenceWorkspaceIDs[reference.id] = contextWorkspaceID
        composer.meetingNamesByID[reference.id] = reference.name
        composer.meetingReferencesByID[reference.id] = reference
    }

}
