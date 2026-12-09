import Foundation

/// Private startup state; never copied as portable workspace content.
package struct OrphanedRecordingRecoveryRecord: Codable, Sendable {
    package var workspaceId: UUID

    package init(
        workspaceId: UUID
    ) {
        self.workspaceId = workspaceId
    }
}
