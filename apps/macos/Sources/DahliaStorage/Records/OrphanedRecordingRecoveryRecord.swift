import DahliaFoundation
import Foundation
import GRDB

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
