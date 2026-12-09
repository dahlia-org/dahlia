import Foundation

/// 要約用 instructions を表す 値。
package struct InstructionRecord: Codable, Identifiable, Equatable, Sendable {
    enum CodingKeys: String, CodingKey {
        case id
        case workspaceId = "workspace_id"
        case name
        case content
        case createdAt
        case updatedAt
    }

    package var id: UUID
    package var workspaceId: UUID
    package var name: String
    package var content: String
    package var createdAt: Date
    package var updatedAt: Date

    package var displayName: String { name.replacingOccurrences(of: "_", with: " ") }

    package init(
        id: UUID,
        workspaceId: UUID,
        name: String,
        content: String,
        createdAt: Date,
        updatedAt: Date
    ) {
        self.id = id
        self.workspaceId = workspaceId
        self.name = name
        self.content = content
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}
