import DahliaFoundation
import Foundation
import GRDB

extension ChatThreadRecord: FetchableRecord, PersistableRecord {
    package static let databaseTableName = "chat_threads"
}
