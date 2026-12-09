import DahliaFoundation
import Foundation
import GRDB

extension ChatRunRecord: FetchableRecord, PersistableRecord {
    package static let databaseTableName = "chat_runs"
}
