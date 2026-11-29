import Foundation

struct ChatThread: Equatable {
    let id: String
    let title: String
    var messages: [ChatMessage]
    let model: String?
    let reasoningEffort: String?
    let approvalMethod: ChatApprovalMethod?
    let earlierMessagesCursor: String?
    var isReadOnly = false
    var parentThread: ChatThreadSummary?
    var lastItemSeq: Int64?
    /// The source and agent shown in the intake breadcrumb.
    var intakeContext: ChatIntakeContext?

    init(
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
