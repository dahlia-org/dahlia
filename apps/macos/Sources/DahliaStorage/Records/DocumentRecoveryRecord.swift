import DahliaFoundation
import Foundation
import GRDB

extension DocumentRecoveryRecord: FetchableRecord, PersistableRecord {
    package static let databaseTableName = "document_recoveries"
}
