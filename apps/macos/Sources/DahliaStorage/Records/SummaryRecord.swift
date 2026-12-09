import DahliaFoundation
import Foundation
import GRDB

extension SummaryRecord: FetchableRecord, PersistableRecord {
    package static let databaseTableName = "summaries"
}
