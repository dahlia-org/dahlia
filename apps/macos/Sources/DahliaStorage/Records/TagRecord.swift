import DahliaFoundation
import Foundation
import GRDB

extension TagRecord: FetchableRecord, PersistableRecord {
    package static let databaseTableName = "tags"
}
