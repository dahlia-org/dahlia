import DahliaDomain
import DahliaFoundation
import Foundation

package extension ChatThreadStore {
    func messagePage(threadID: String, before: Int64? = nil, limit: Int = 40) throws -> ChatMessagePage {
        let page = try itemsPage(threadID: threadID, before: before, limit: limit)
        return ChatMessagePage(
            messages: ChatHistoryCodec.messages(page.items), earlierCursor: page.earlierCursor, lastItemSeq: page.lastItemSeq
        )
    }

    @concurrent
    func loadThread(id: String, accountID: String, approvalMethod: ChatApprovalMethod?) async throws -> ChatThread {
        let value = try presentation(threadID: id, accountID: accountID)
        return ChatThread(
            id: value.id, title: value.title, messages: ChatHistoryCodec.messages(value.page.items),
            model: value.model, reasoningEffort: value.reasoningEffort, approvalMethod: approvalMethod,
            earlierMessagesCursor: value.page.earlierCursor, isReadOnly: value.isReadOnly, parentThread: value.parent,
            lastItemSeq: value.page.lastItemSeq, intakeContext: value.intakeContext
        )
    }

    @concurrent
    func earlierMessages(threadID: String, accountID: String, before: Int64) async throws -> ChatMessagePage {
        _ = try thread(id: threadID, accountID: accountID)
        return try messagePage(threadID: threadID, before: before)
    }
}
