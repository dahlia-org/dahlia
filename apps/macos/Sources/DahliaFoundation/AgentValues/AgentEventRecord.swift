import Foundation

/// A signal for Super Agent, with enough reference information for a task to read its source again.
package struct AgentEventRecord: Codable, Identifiable, Sendable {
    package var id: String
    package var agentID: String
    package var sourceID: String?
    package var key: String?
    package var topic: String?
    package var note: String
    package var ref: String?
    package var batchSessionID: UUID?
    package var occurredAt: Date
    package var taskID: String?
    package var handledAt: Date?
    package var createdAt: Date
    /// The source item's page, set only by the app from provider metadata, never from model-written text.
    package var url: String?

    package init(
        id: String,
        agentID: String,
        sourceID: String? = nil,
        key: String? = nil,
        topic: String? = nil,
        note: String,
        ref: String? = nil,
        occurredAt: Date,
        taskID: String? = nil,
        handledAt: Date? = nil,
        createdAt: Date,
        url: String? = nil
    ) {
        self.id = id
        self.agentID = agentID
        self.sourceID = sourceID
        self.key = key
        self.topic = topic
        self.note = note
        self.ref = ref
        self.occurredAt = occurredAt
        self.taskID = taskID
        self.handledAt = handledAt
        self.createdAt = createdAt
        self.url = url
    }
}
