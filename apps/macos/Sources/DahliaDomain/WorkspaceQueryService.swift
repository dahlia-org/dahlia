import Foundation
import GRDB

package struct AccessibleWorkspace: Encodable {
    package let id: UUID
    package let name: String
    package let accountType: String
    package let accountID: String
    package let accessState: String
    package let freshness: String
}

package enum WorkspaceEntity: String {
    case meeting = "meetings"
    case project = "projects"
    case artifact = "artifacts"
}

package extension MeetingAccessStore {
    func accessibleWorkspaces(scope workspaceScope: UUID?) throws -> [AccessibleWorkspace] {
        try readAccess.read { db in
            let rows = try Row.fetchAll(db, sql: """
            SELECT id, name
            FROM workspaces ORDER BY name, id
            """)
            return rows.compactMap { row in
                let id: UUID = row["id"]
                guard workspaceScope == nil || workspaceScope == id else { return nil }
                return AccessibleWorkspace(
                    id: id, name: row["name"], accountType: "local", accountID: "local",
                    accessState: "local", freshness: "local"
                )
            }
        }
    }

    var hasAccountScope: Bool { accountScope != nil }

    func validateSchema() throws {
        try readAccess.read(validateSchema(in:))
    }

    func workspaceID(of entity: WorkspaceEntity, id: UUID) throws -> UUID? {
        try readAccess.read { db in
            try UUID.fetchOne(db, sql: "SELECT workspace_id FROM \(entity.rawValue) WHERE id = ?", arguments: [id])
        }
    }

    func screenshotWorkspaceOwners(_ ids: [UUID]) throws -> [UUID: UUID] {
        guard !ids.isEmpty else { return [:] }
        let placeholders = Array(repeating: "?", count: ids.count).joined(separator: ", ")
        return try readAccess.read { db in
            try Dictionary(Row.fetchAll(db, sql: """
            SELECT meeting_images.id, meetings.workspace_id FROM meeting_images
            JOIN meetings ON meetings.id = meeting_images.meetingId
            WHERE meeting_images.id IN (\(placeholders))
            """, arguments: StatementArguments(ids)).map { ($0["id"] as UUID, $0["workspace_id"] as UUID) }) { first, _ in first }
        }
    }
}
