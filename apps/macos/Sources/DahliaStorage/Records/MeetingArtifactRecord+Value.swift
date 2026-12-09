import Foundation

/// A meeting's link to an artifact in the same Workspace. Deleting either side removes only the link.
package struct MeetingArtifactRecord: Codable, Sendable {
    package var meetingId: UUID
    package var artifactId: UUID
    package var createdAt: Date

    package init(
        meetingId: UUID,
        artifactId: UUID,
        createdAt: Date
    ) {
        self.meetingId = meetingId
        self.artifactId = artifactId
        self.createdAt = createdAt
    }
}
