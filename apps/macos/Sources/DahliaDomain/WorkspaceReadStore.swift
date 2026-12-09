import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB

/// Workspace browsing queries; callers receive bounded projections and never a database connection.
package struct WorkspaceReadStore: Sendable {
    let database: any DatabaseReader

    package init(database: any DatabaseReader) { self.database = database }

    package struct RecentMeeting: Equatable, Identifiable, Sendable {
        package let id: UUID
        package let name: String
        package let updatedAt: Date
    }

    package func projectMeetingPage(
        key: MeetingProjectKey, workspaceID: UUID, after cursor: MeetingSidebarCursor?, limit: Int
    ) async throws -> MeetingSidebarPage {
        try await database.read {
            try SearchQueryService.fetchMeetingProjectPage(key: key, workspaceId: workspaceID, after: cursor, limit: limit, in: $0)
        }
    }

    package func projectHierarchyMeetingPage(
        projectIDs: [UUID],
        workspaceID: UUID,
        dateInterval: DateInterval? = nil,
        after cursor: MeetingSidebarCursor? = nil,
        limit: Int
    ) async throws -> MeetingSidebarPage {
        try await database.read {
            try SearchQueryService.fetchProjectHierarchyMeetingPage(
                projectIds: projectIDs, workspaceId: workspaceID, dateInterval: dateInterval, after: cursor, limit: limit, in: $0
            )
        }
    }

    package func recentMeetings(workspaceID: UUID, limit: Int) -> AsyncThrowingStream<[RecentMeeting], any Error> {
        databaseProjection(in: database) { db in
            try Row.fetchAll(db, sql: """
            SELECT id, name, updatedAt FROM meetings WHERE workspace_id = ? ORDER BY updatedAt DESC, id DESC LIMIT ?
            """, arguments: [workspaceID, max(0, limit)]).map {
                RecentMeeting(id: $0["id"], name: $0["name"], updatedAt: $0["updatedAt"])
            }
        }
    }
}

package extension WorkspaceReadStore {
    @MainActor
    func observeWorkspace(id: UUID) -> StoreObservation<WorkspaceRecord?> {
        StoreObservation(database: database, observation: ValueObservation.tracking { db in
            try WorkspaceRecord.fetchOne(db, key: id)
        })
    }
}
