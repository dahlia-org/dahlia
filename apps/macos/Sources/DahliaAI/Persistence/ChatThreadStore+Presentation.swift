import DahliaDomain
import DahliaFoundation
import Foundation

package extension ChatThreadStore {
    @concurrent
    func markSeen(id: String, accountID: String, through seq: Int64) async throws {
        try markThreadSeen(id: id, accountID: accountID, through: seq)
    }

    func messagePage(threadID: String, before: Int64? = nil, limit: Int = 40) throws -> ChatMessagePage {
        let page = try conversationPage(threadID: threadID, before: before, limit: limit)
        let items = try page.records.map(ChatItem.init)
        return ChatMessagePage(
            messages: ChatHistoryCodec.messages(items), earlierCursor: page.earlierCursor, lastItemSeq: page.lastItemSeq
        )
    }

    @concurrent
    func loadThread(id: String, accountID: String, approvalMethod: ChatApprovalMethod?) async throws -> ChatThread {
        try snapshot(of: thread(id: id, accountID: accountID), approvalMethod: approvalMethod)
    }

    /// Attachment reads the same page synchronously so no live events can arrive between history and subscription.
    internal func snapshot(of record: ChatThreadRecord, approvalMethod: ChatApprovalMethod?) throws -> ChatThread {
        let page = try messagePage(threadID: record.id)
        return try ChatThread(
            id: record.id, title: record.title, messages: page.messages,
            model: record.model, reasoningEffort: record.reasoningEffort, approvalMethod: approvalMethod,
            earlierMessagesCursor: page.earlierCursor, isReadOnly: record.scheduleID != nil || isRetiredBotThread(record.id),
            parentThread: parentSummary(for: record), lastItemSeq: page.lastItemSeq, intakeContext: intakeContext(record.id)
        )
    }

    @concurrent
    func earlierMessages(threadID: String, accountID: String, before: Int64) async throws -> ChatMessagePage {
        _ = try thread(id: threadID, accountID: accountID)
        return try messagePage(threadID: threadID, before: before)
    }
}
