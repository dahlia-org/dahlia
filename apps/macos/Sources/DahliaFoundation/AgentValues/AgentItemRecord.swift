import Foundation

/// One row of the user's inbox: a question, a report, or a suggestion from Super Agent. `revision` is
/// the version the user answers; an answer to an older one changes nothing.
package struct AgentItemRecord: Codable, Identifiable, Equatable, Sendable {
    package var id: String
    package var agentID: String
    package var kind: String
    package var status: String
    package var taskID: String?
    package var title: String
    package var body: String
    package var options: String
    package var recommended: Int?
    package var answer: String?
    package var revision: Int
    package var createdAt: Date
    package var updatedAt: Date

    // The row initializer preserves the released schema and its existing call sites.

    package init(
        id: String,
        agentID: String,
        kind: String,
        status: String,
        taskID: String? = nil,
        title: String,
        body: String,
        options: String,
        recommended: Int? = nil,
        answer: String? = nil,
        revision: Int,
        createdAt: Date,
        updatedAt: Date
    ) {
        self.id = id
        self.agentID = agentID
        self.kind = kind
        self.status = status
        self.taskID = taskID
        self.title = title
        self.body = body
        self.options = options
        self.recommended = recommended
        self.answer = answer
        self.revision = revision
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}
