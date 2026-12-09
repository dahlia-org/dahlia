import DahliaDomain
import Foundation

/// A meeting action keeps its target across selection changes and retries, but reloads the meeting each attempt.
package struct ChatMeetingTarget: Equatable, Sendable {
    package let workspaceID: UUID
    package let meetingID: UUID
    package let dbQueue: any WriteDatabase

    package static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.workspaceID == rhs.workspaceID && lhs.meetingID == rhs.meetingID && lhs.dbQueue === rhs.dbQueue
    }

    package init(workspaceID: UUID, meetingID: UUID, dbQueue: any WriteDatabase) {
        self.workspaceID = workspaceID
        self.meetingID = meetingID
        self.dbQueue = dbQueue
    }
}
