import DahliaFoundation
import Foundation
import GRDB

extension FileTextBodyRecord: FetchableRecord, PersistableRecord {
    package static let databaseTableName = "file_text_bodies"
}
