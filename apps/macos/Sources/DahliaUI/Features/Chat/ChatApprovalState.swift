import DahliaAI
import DahliaDomain
import DahliaFoundation
import Foundation
import Observation

@MainActor
@Observable
package final class ChatApprovalState {
    package var selectedApprovalMethod: ChatApprovalMethod = .autoReview

    package var pendingApprovals: [ChatApprovalRequest] = []

    package var pendingUserInput: ChatUserInputRequest?

    package var respondingApprovalID: String?

    package var respondingUserInputID: String?

    package var pendingApproval: ChatApprovalRequest? {
        pendingApprovals.first
    }

    @ObservationIgnored var approvalDecisionReadyID: String?

    @ObservationIgnored var approvalRearmTask: Task<Void, Never>?

    @ObservationIgnored var syncedApprovalMethod: ChatApprovalMethod?

    @ObservationIgnored var approvalMethodUpdateTask: Task<Void, Never>?

    @ObservationIgnored var approvalMethodUpdateErrorMessage: String?

    @ObservationIgnored var approvalMethodSelectionGeneration: UInt = 0

    @ObservationIgnored var restoreSelectionGeneration: UInt?

    package init() {}

    package func rearmNextApprovalAfterInteractionBoundary() {
        approvalRearmTask?.cancel()
        guard let nextID = pendingApprovals.first?.id else {
            approvalDecisionReadyID = nil
            approvalRearmTask = nil
            return
        }
        approvalDecisionReadyID = nil
        approvalRearmTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled,
                  self?.pendingApprovals.first?.id == nextID else { return }
            self?.approvalDecisionReadyID = nextID
            self?.approvalRearmTask = nil
        }
    }

    package func resolvePendingApproval(_ id: String) {
        let wasPresented = pendingApprovals.first?.id == id
        pendingApprovals.removeAll { $0.id == id }
        if respondingApprovalID == id {
            respondingApprovalID = nil
        }
        if wasPresented {
            rearmNextApprovalAfterInteractionBoundary()
        }
    }

    package func resolvePendingUserInput(_ id: String) {
        guard pendingUserInput?.id == id else { return }
        pendingUserInput = nil
        respondingUserInputID = nil
    }
}
