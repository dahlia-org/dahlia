import Foundation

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
