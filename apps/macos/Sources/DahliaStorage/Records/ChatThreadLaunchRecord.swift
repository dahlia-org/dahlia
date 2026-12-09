import DahliaFoundation
import Foundation
import GRDB

/// An idle launch has no run in which to keep its retry key.
package struct ChatThreadLaunchRecord: Codable, Sendable {
    package var requesterID: String
    package var rootRunID: UUID
    package var requestID: String
    package var threadID: String

    package init(
        requesterID: String,
        rootRunID: UUID,
        requestID: String,
        threadID: String
    ) {
        self.requesterID = requesterID
        self.rootRunID = rootRunID
        self.requestID = requestID
        self.threadID = threadID
    }
}

extension ChatThreadLaunchRecord: FetchableRecord, PersistableRecord {
    package static let databaseTableName = "chat_thread_launches"
}
