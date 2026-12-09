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

    /// Applies the operations in one short transaction; the first update creates the Canvas.
    func updateMeetingCanvas(meetingID: UUID, operations: [JSONValue]) throws -> MeetingCanvasState {
        try requireWriteAccess()
        let state = try writeAccess.write { db in
            try requireCanvasMeeting(meetingID, in: db)
            let stored = try storedCanvas(meetingID: meetingID, in: db)
            var canvas = stored.canvas
            try canvas.apply(operations)
            let body = try String(decoding: canvas.data(), as: UTF8.self)
            let now = Date()
            try db.execute(sql: """
            INSERT INTO meeting_canvases (meetingId, body, revision, createdAt, updatedAt) VALUES (?, ?, 1, ?, ?)
            ON CONFLICT(meetingId) DO UPDATE SET body = excluded.body, revision = revision + 1, updatedAt = excluded.updatedAt
            """, arguments: [meetingID, body, now, now])
            return MeetingCanvasState(meetingID: meetingID, canvas: canvas, revision: stored.revision + 1)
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
        return try MeetingCanvasState(meetingID: meetingID, canvas: MeetingCanvas(data: Data(body.utf8)), revision: row["revision"])
    }
}
