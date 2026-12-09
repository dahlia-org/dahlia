import DahliaFoundation
import Foundation

package extension SearchQueryService {
    static func searchScreenshotPage(
        workspaceID: UUID,
        criteria: MeetingSearchCriteria,
        after cursor: ScreenshotSearchCursor? = nil,
        limit: Int,
        dbQueue: AppDataStore
    ) async throws -> ScreenshotSearchPage {
        try await searchScreenshotPage(workspaceID: workspaceID, criteria: criteria, after: cursor, limit: limit, dbQueue: dbQueue.writer)
    }

    static func searchChatPage(
        accountID: String,
        criteria: MeetingSearchCriteria,
        offset: Int = 0,
        limit: Int = 25,
        callerAgentID: String? = nil,
        topLevelOnly: Bool = false,
        dbQueue: AppDataStore
    ) async throws -> (threads: [ChatThreadSummary], hasMore: Bool) {
        try await searchChatPage(
            accountID: accountID,
            criteria: criteria,
            offset: offset,
            limit: limit,
            callerAgentID: callerAgentID,
            topLevelOnly: topLevelOnly,
            dbQueue: dbQueue.writer
        )
    }

    static func searchMeetingSidebarPage(
        workspaceId: UUID,
        query: String,
        rankingPolicy: MeetingSearchRankingPolicy = .standard,
        after cursor: MeetingSearchCursor? = nil,
        limit: Int,
        dbQueue: AppDataStore
    ) async throws -> MeetingSearchPage {
        try await searchMeetingSidebarPage(
            workspaceId: workspaceId,
            query: query,
            rankingPolicy: rankingPolicy,
            after: cursor,
            limit: limit,
            dbQueue: dbQueue.writer
        )
    }

    static func searchMeetingSidebarPage(
        workspaceId: UUID,
        criteria: MeetingSearchCriteria,
        rankingPolicy: MeetingSearchRankingPolicy = .standard,
        after cursor: MeetingSearchCursor? = nil,
        limit: Int,
        dbQueue: AppDataStore
    ) async throws -> MeetingSearchPage {
        try await searchMeetingSidebarPage(
            workspaceId: workspaceId,
            criteria: criteria,
            rankingPolicy: rankingPolicy,
            after: cursor,
            limit: limit,
            dbQueue: dbQueue.writer
        )
    }

    static func searchProjectIDs(workspaceID: UUID, query: String, limit: Int, dbQueue: AppDataStore) async throws -> [UUID] {
        try await searchProjectIDs(workspaceID: workspaceID, query: query, limit: limit, dbQueue: dbQueue.writer)
    }
}
