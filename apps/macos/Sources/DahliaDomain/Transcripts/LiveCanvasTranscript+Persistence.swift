import DahliaFoundation
import Foundation
import GRDB

package extension LiveCanvasTranscript {
    static func snapshot(meetingID: UUID, after position: Int64, screenshotAfter: Int64, in db: Database) throws -> Snapshot {
        try Snapshot(
            lines: ArraySlice(lines(meetingID: meetingID, after: position, limit: Int.max, in: db)),
            screenshots: ArraySlice(screenshots(meetingID: meetingID, after: screenshotAfter, limit: Int.max, in: db))
        )
    }

    /// Speech of the meeting saved after `position`, in save order.
    static func lines(meetingID: UUID, after position: Int64, limit: Int = batchLimit, in db: Database) throws -> [Line] {
        try Row.fetchAll(db, sql: """
        SELECT t.rowid AS position, b.text FROM transcript_segments t JOIN transcript_segment_bodies b ON b.segmentId = t.id
        WHERE t.meetingId = ? AND t.rowid > ? ORDER BY t.rowid LIMIT ?
        """, arguments: [meetingID, position, limit]).map { Line(position: $0["position"], text: $0["text"]) }
    }

    /// Screenshots of the meeting saved after `position`, in save order.
    static func screenshots(
        meetingID: UUID, after position: Int64, limit: Int = screenshotLimit, in db: Database
    ) throws -> [Screenshot] {
        // `meeting_images` is a view; its rows are the meeting's screenshot attachments.
        try Row.fetchAll(db, sql: """
        SELECT a.rowid AS position, a.id FROM meeting_attachments a JOIN files f ON f.id = a.fileId
        WHERE a.meetingId = ? AND a.rowid > ? AND json_extract(f.metadata, '$.source') = 'screenshot' ORDER BY a.rowid LIMIT ?
        """, arguments: [meetingID, position, limit]).map { Screenshot(position: $0["position"], id: $0["id"]) }
    }

    static func lastPositions(meetingID: UUID, in db: Database) throws -> (speech: Int64, screenshot: Int64) {
        let speech = try Int64.fetchOne(db, sql: "SELECT MAX(rowid) FROM transcript_segments WHERE meetingId = ?", arguments: [meetingID])
        let screenshot = try Int64.fetchOne(db, sql: "SELECT MAX(rowid) FROM meeting_attachments WHERE meetingId = ?", arguments: [meetingID])
        return (speech ?? 0, screenshot ?? 0)
    }

}
