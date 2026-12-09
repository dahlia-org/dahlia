import DahliaFoundation
import Foundation
import GRDB

extension DocumentPrivateCopyRecord: FetchableRecord, PersistableRecord {
    package static let databaseTableName = "document_private_copies"
}
