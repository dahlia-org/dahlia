import DahliaDomain
import DahliaFoundation
import Foundation

package extension ChatThreadStore {
    struct ItemsPage: Sendable {
        package let items: [ChatItem]
        package let earlierCursor: String?
        package let lastItemSeq: Int64?
    }

    struct Presentation: Sendable {
        package let id: String
        package let title: String
        package let model: String?
        package let reasoningEffort: String?
        package let isReadOnly: Bool
        package let parent: ChatThreadSummary?
        package let intakeContext: ChatIntakeContext?
        package let page: ItemsPage
    }

    func itemsPage(threadID: String, before: Int64? = nil, limit: Int = 40) throws -> ItemsPage {
        let page = try conversationPage(threadID: threadID, before: before, limit: limit)
        return try ItemsPage(items: page.records.map(ChatItem.init), earlierCursor: page.earlierCursor, lastItemSeq: page.lastItemSeq)
    }

    func presentation(threadID: String, accountID: String) throws -> Presentation {
        let record = try thread(id: threadID, accountID: accountID)
        return try Presentation(
            id: record.id, title: record.title, model: record.model, reasoningEffort: record.reasoningEffort,
            isReadOnly: record.scheduleID != nil || AgentDirectoryStore.isRetiredBotThread(record.id, in: dbQueue),
            parent: parentSummary(for: record), intakeContext: AgentInboxService.intakeContext(threadID: record.id, in: dbQueue),
            page: itemsPage(threadID: record.id)
        )
    }

    @concurrent
    func markSeen(id: String, accountID: String, through seq: Int64) async throws {
        try markThreadSeen(id: id, accountID: accountID, through: seq)
    }
}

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
