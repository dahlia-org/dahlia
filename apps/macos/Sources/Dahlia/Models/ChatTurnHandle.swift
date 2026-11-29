import Foundation

struct ChatTurnHandle: Sendable {
    let id: UUID
    let events: AsyncThrowingStream<ChatTurnEvent, any Error>
    let approvalMethod: ChatApprovalMethod?
    let isCommand: Bool
    var snapshot: ChatThread?

    init(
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
