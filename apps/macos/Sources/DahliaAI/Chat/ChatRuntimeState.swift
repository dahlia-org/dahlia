import Foundation

package struct ChatRuntimeState: Sendable {
    package let threadID: String
    package let accountID: String
    package let turnID: UUID
    package let approvals: [ChatApprovalRequest]
    /// `running`, `queued`, or `settled`: the thread is idle and `turnID` is the last run it ended in this app session.
    package var status = "running"

    package init(threadID: String, accountID: String, turnID: UUID, approvals: [ChatApprovalRequest], status: String = "running") {
        self.threadID = threadID
        self.accountID = accountID
        self.turnID = turnID
        self.approvals = approvals
        self.status = status
    }
}
