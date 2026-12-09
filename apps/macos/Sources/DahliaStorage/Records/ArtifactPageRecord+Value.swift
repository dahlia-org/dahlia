import Foundation

/// One page of an artifact. `revision` changes only with the body; `position` is display order.
package struct ArtifactPageRecord: Codable, Sendable {
    package var id: UUID
    package var artifactId: UUID
    package var position: Int
    /// The page as JSON in its kind's notation; references inside it are public TypeIDs.
    package var body: String
    package var revision: Int
    package var updatedAt: Date

    package init(
        id: UUID,
        artifactId: UUID,
        position: Int,
        body: String,
        revision: Int,
        updatedAt: Date
    ) {
        self.id = id
        self.artifactId = artifactId
        self.position = position
        self.body = body
        self.revision = revision
        self.updatedAt = updatedAt
    }
}
