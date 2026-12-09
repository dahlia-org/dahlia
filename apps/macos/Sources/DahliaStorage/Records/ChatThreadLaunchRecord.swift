import DahliaFoundation
import Foundation
import GRDB

extension ChatThreadLaunchRecord: FetchableRecord, PersistableRecord {
    package static let databaseTableName = "chat_thread_launches"
}
