import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB

package extension WorkspaceReadStore {
    func meetingPage(workspaceId: UUID, cursor: MeetingSidebarCursor?, limit: Int) async throws -> MeetingSidebarPage {
        try await database.read { db in
            try SearchQueryService.fetchMeetingSidebarPage(
                workspaceId: workspaceId,
                after: cursor,
                limit: limit,
                in: db
            )

        }
    }

    func allWorkspacesForSettings() async throws -> [WorkspaceRecord] {
        try await database.read { db in
            try WorkspaceRecord.order(Column("lastOpenedAt").desc, Column("createdAt").desc).fetchAll(db)

        }
    }

    func workspace(id: UUID) async throws -> WorkspaceRecord? {
        try await database.read { db in try WorkspaceRecord.fetchOne(db, key: id)
        }
    }
}
