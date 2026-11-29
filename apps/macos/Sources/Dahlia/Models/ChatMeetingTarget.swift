import Foundation
import GRDB

/// A meeting action keeps its target across selection changes and retries, but reloads the meeting each attempt.
struct ChatMeetingTarget: Equatable, Sendable {
    let workspaceID: UUID
    let meetingID: UUID
    let dbQueue: any DatabaseWriter

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.workspaceID == rhs.workspaceID && lhs.meetingID == rhs.meetingID && lhs.dbQueue === rhs.dbQueue
    }
}
