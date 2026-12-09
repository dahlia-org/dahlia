import DahliaFoundation
import Foundation

package struct ChatTurnHandle: Sendable {
    package let id: UUID
    package let events: AsyncThrowingStream<ChatTurnEvent, any Error>
    package let approvalMethod: ChatApprovalMethod?
    package let isCommand: Bool
    package var snapshot: ChatThread?

    package init(
        id: UUID,
        events: AsyncThrowingStream<ChatTurnEvent, any Error>,
        approvalMethod: ChatApprovalMethod? = nil,
        snapshot: ChatThread? = nil,
        isCommand: Bool = false
    ) {
        self.id = id
        self.events = events
        self.approvalMethod = approvalMethod
        self.snapshot = snapshot
        self.isCommand = isCommand
    }
}
