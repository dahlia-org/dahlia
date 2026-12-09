import Foundation

/// A Workspace-owned artifact (now `slides`) that agents write through `dahlia-mcp`; its pages are `artifact_pages` rows.
package struct ArtifactRecord: Codable, Sendable {
    package var id: UUID
    package var workspaceId: UUID
    package var kind: String
    package var apiVersion: String
    package var title: String
    /// Kind-specific attributes as JSON; slides keep `theme` and `authorNotes`.
    package var header: String
    package var revision: Int
    package var createdAt: Date
    package var updatedAt: Date

    enum CodingKeys: String, CodingKey {
        case workspaceId = "workspace_id"
        case id, kind, apiVersion, title, header, revision, createdAt, updatedAt
    }

    package init(
        id: UUID,
        workspaceId: UUID,
        kind: String,
        apiVersion: String,
        title: String,
        header: String,
        revision: Int,
        createdAt: Date,
        updatedAt: Date
    ) {
        self.id = id
        self.workspaceId = workspaceId
        self.kind = kind
        self.apiVersion = apiVersion
        self.title = title
        self.header = header
        self.revision = revision
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}
