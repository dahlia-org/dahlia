import DahliaFoundation
import Foundation

package struct ChatTurnHandle: Sendable {
    package let id: UUID
    package let events: AsyncThrowingStream<ChatTurnEvent, any Error>
    package let approvalMethod: ChatApprovalMethod?
    package let defersSteering: Bool
    package var snapshot: ChatThread?

    package init(
        id: UUID,
        events: AsyncThrowingStream<ChatTurnEvent, any Error>,
        approvalMethod: ChatApprovalMethod? = nil,
        snapshot: ChatThread? = nil,
        defersSteering: Bool = false
    ) {
        self.id = id
        self.events = events
        self.approvalMethod = approvalMethod
        self.snapshot = snapshot
        self.defersSteering = defersSteering
    }
}

/// The manual input was not accepted. Follow this run before retrying it.
package struct ChatAutomaticTurnInProgress: Error {
    package let handle: ChatTurnHandle
}
