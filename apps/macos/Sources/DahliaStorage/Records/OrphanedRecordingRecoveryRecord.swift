import DahliaFoundation
import Foundation
import GRDB

/// Private startup state; never copied as portable workspace content.
package struct OrphanedRecordingRecoveryRecord: Codable, Sendable {
    package var workspaceId: UUID

    package init(
        workspaceId: UUID
    ) {
        self.workspaceId = workspaceId
    }
}

extension OrphanedRecordingRecoveryRecord: FetchableRecord, PersistableRecord {
    package static let databaseTableName = "orphaned_recording_recoveries"

    package static func createTableIfNeeded(in db: Database) throws {
        try db.create(table: databaseTableName, ifNotExists: true) { table in
            // The parent changes from vaults to workspaces during historical migrations.
            // Keep this checkpoint independent of their rebuilds; finish validates ownership.
            table.primaryKey("workspaceId", .blob).notNull()
        }
    }
}
