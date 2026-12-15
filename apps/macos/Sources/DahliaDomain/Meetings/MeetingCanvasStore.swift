import DahliaFoundation
import Foundation
import GRDB

public struct MeetingCanvasState: Equatable, Sendable {
    public let meetingID: UUID
    public let canvas: MeetingCanvas
    /// 0 until the first update creates the Canvas.
    public let revision: Int
}

public extension MeetingAccessStore {
    /// The meeting's Canvas, or an empty one at revision 0.
    func meetingCanvas(meetingID: UUID) throws -> MeetingCanvasState {
        try readAccess.read { db in
            try requireCanvasMeeting(meetingID, in: db)
            return try storedCanvas(meetingID: meetingID, in: db)
        }
    }

    /// Only the user can remove an unreadable board. Check inside the write transaction.
    func updateMeetingCanvas(meetingID: UUID, canvas: MeetingCanvas) throws -> MeetingCanvasState {
        try requireWriteAccess()
        try canvas.validate()
        let state = try writeAccess.write { db in
            try requireCanvasMeeting(meetingID, in: db)
            _ = try storedCanvas(meetingID: meetingID, in: db)
            let now = Date()
            let revision = try Int.fetchOne(db, sql: """
            INSERT INTO meeting_canvases (meetingId, body, revision, createdAt, updatedAt) VALUES (?, ?, 1, ?, ?)
            ON CONFLICT(meetingId) DO UPDATE SET body = excluded.body, revision = revision + 1, updatedAt = excluded.updatedAt
            RETURNING revision
            """, arguments: [meetingID, canvas.source, now, now])!
            return MeetingCanvasState(meetingID: meetingID, canvas: canvas, revision: revision)
        }
        DahliaMeetingCanvasChangeNotification.post(meetingID: meetingID)
        return state
    }

    private func requireCanvasMeeting(_ meetingID: UUID, in db: Database) throws {
        _ = try fetchWorkspace(in: db)
        guard try db.tableExists("meeting_canvases") else { throw MeetingAccessError.databaseUpgradeRequired }
        guard try Bool.fetchOne(
            db,
            sql: "SELECT EXISTS(SELECT 1 FROM meetings WHERE id = ? AND workspace_id = ?)",
            arguments: [meetingID, workspaceID]
        ) == true else { throw MeetingAccessError.meetingNotFound }
    }

    private func storedCanvas(meetingID: UUID, in db: Database) throws -> MeetingCanvasState {
        guard let row = try Row.fetchOne(
            db, sql: "SELECT body, revision FROM meeting_canvases WHERE meetingId = ?", arguments: [meetingID]
        ) else { return MeetingCanvasState(meetingID: meetingID, canvas: MeetingCanvas(), revision: 0) }
        let body: String = row["body"]
        guard let canvas = try? MeetingCanvas(data: Data(body.utf8)) else {
            throw MeetingCanvasError("Cannot read the saved Canvas. Only the user can delete it in Dahlia before starting a new board.")
        }
        return MeetingCanvasState(meetingID: meetingID, canvas: canvas, revision: row["revision"])
    }
}
