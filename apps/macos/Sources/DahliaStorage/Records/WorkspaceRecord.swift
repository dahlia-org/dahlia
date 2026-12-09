import DahliaFoundation
import Foundation
import GRDB

extension WorkspaceRecord: FetchableRecord, PersistableRecord {
    package static let databaseTableName = "workspaces"
}
