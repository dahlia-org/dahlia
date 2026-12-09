import DahliaDomain
import DahliaFoundation
import Foundation

package struct ChatThread: Equatable, Sendable {
    package let id: String
    package let title: String
    package var messages: [ChatMessage]
    package let model: String?
    package let reasoningEffort: String?
    package let approvalMethod: ChatApprovalMethod?
    package let earlierMessagesCursor: String?
    package var isReadOnly = false
    package var parentThread: ChatThreadSummary?
    package var lastItemSeq: Int64?
    /// The source and agent shown in the intake breadcrumb.
    package var intakeContext: ChatIntakeContext?

    package init(
        id: String,
        title: String,
        messages: [ChatMessage],
        model: String?,
        reasoningEffort: String?,
        approvalMethod: ChatApprovalMethod? = nil,
        earlierMessagesCursor: String? = nil,
        isReadOnly: Bool = false,
        parentThread: ChatThreadSummary? = nil,
        lastItemSeq: Int64? = nil,
        intakeContext: ChatIntakeContext? = nil
    ) {
        self.intakeContext = intakeContext
        self.isReadOnly = isReadOnly
        self.parentThread = parentThread
        self.lastItemSeq = lastItemSeq
        self.id = id
        self.title = title
        self.messages = messages
        self.model = model
        self.reasoningEffort = reasoningEffort
        self.approvalMethod = approvalMethod
        self.earlierMessagesCursor = earlierMessagesCursor
    }
}
