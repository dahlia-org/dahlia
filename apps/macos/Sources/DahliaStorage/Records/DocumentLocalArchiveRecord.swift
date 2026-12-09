import DahliaFoundation
import Foundation
import GRDB

extension DocumentLocalArchiveRecord: FetchableRecord, PersistableRecord {
    package static let databaseTableName = "document_local_archives"
}
