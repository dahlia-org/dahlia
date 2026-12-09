import DahliaDomain
import DahliaFoundation
import DahliaStorage
import Foundation

/// Store-assigned identity; remote item IDs and cursors are opaque to callers.
package struct ChatItem: Sendable {
    package let id: String
    package let data: JSONValue
    package let createdAt: Date
    package var runID: UUID?
    package init(id: String, data: JSONValue, createdAt: Date, runID: UUID? = nil) {
        self.id = id
        self.data = data
        self.createdAt = createdAt
        self.runID = runID
    }
}

package extension ChatItem {
    init(_ record: ChatItemRecord) throws {
        try self.init(
            id: record.id.uuidString.lowercased(),
            data: JSONDecoder().decode(JSONValue.self, from: Data(record.data.utf8)),
            createdAt: record.createdAt,
            runID: record.runID
        )
    }
}
