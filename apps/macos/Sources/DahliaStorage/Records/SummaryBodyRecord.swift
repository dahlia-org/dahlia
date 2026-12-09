import DahliaFoundation
import Foundation
import GRDB

extension SummaryBodyRecord: FetchableRecord, PersistableRecord {
    package static let databaseTableName = "summary_bodies"
}
