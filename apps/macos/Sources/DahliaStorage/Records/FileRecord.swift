import DahliaFoundation
import Foundation
import GRDB

extension FileRecord: FetchableRecord, PersistableRecord {
    package static let databaseTableName = "files"
}
