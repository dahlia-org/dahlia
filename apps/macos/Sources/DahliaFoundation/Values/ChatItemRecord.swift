import Foundation

package struct ChatItemRecord: Codable, Sendable {
    package var id: UUID
    package var threadID: String
    package var seq: Int64
    package var data: String
    package var createdAt: Date
    package var runID: UUID?

    package init(
        id: UUID,
        threadID: String,
        seq: Int64,
        data: String,
        createdAt: Date,
        runID: UUID? = nil
    ) {
        self.id = id
        self.threadID = threadID
        self.seq = seq
        self.data = data
        self.createdAt = createdAt
        self.runID = runID
    }
}
