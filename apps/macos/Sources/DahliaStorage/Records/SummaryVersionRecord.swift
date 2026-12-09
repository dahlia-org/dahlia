import DahliaFoundation
import Foundation
import GRDB

extension SummaryVersionRecord: FetchableRecord, PersistableRecord {
    package static let databaseTableName = "summary_versions"
}
