import DahliaFoundation
import Foundation

package struct ChatThreadSummary: Identifiable, Equatable, Sendable {
    package let id: String
    package let title: String
    package let updatedAt: Date
    package var parentThreadID: String?
    package var status = "idle"
    package var isUnread = false
    package var firstMessage: String?
    package var model: String?
    package var requestMessageID: String?
    package var requestRunID: UUID?
    package var startedAt: Date?
    package var completedAt: Date?
    package var lastResponseAt: Date?
    package var lastItemSeq: Int64?
    package var settledAt: Date?

    package var hasUnseenCompletion: Bool {
        isUnread && (status == "idle" || status == "completed")
    }

    package static func sidebarThreads(_ threads: [Self]) -> [Self] {
        threads.filter { $0.parentThreadID == nil }
    }

    package static func treeOrder(_ threads: [Self]) -> [Self] {
        let ids = Set(threads.map(\.id))
        let children = Dictionary(grouping: threads, by: \.parentThreadID)
        return threads.filter { thread in
            thread.parentThreadID.map { !ids.contains($0) } ?? true
        }.flatMap { [$0] + (children[$0.id] ?? []) }
    }

    package init(
        id: String,
        title: String,
        updatedAt: Date,
        parentThreadID: String? = nil,
        status: String = "idle",
        isUnread: Bool = false,
        firstMessage: String? = nil,
        model: String? = nil,
        requestMessageID: String? = nil,
        requestRunID: UUID? = nil,
        startedAt: Date? = nil,
        completedAt: Date? = nil,
        lastResponseAt: Date? = nil,
        lastItemSeq: Int64? = nil,
        settledAt: Date? = nil
    ) {
        self.id = id
        self.title = title
        self.updatedAt = updatedAt
        self.parentThreadID = parentThreadID
        self.status = status
        self.isUnread = isUnread
        self.firstMessage = firstMessage
        self.model = model
        self.requestMessageID = requestMessageID
        self.requestRunID = requestRunID
        self.startedAt = startedAt
        self.completedAt = completedAt
        self.lastResponseAt = lastResponseAt
        self.lastItemSeq = lastItemSeq
        self.settledAt = settledAt
    }
}
