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
