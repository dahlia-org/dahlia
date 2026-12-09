import DahliaFoundation
import Foundation
import GRDB

/// One read of an `events/stream` over a meeting's current confirmed transcript.
package struct TranscriptStreamPage {
    package let segments: [TranscriptEntry]
    /// The helper's in-memory position, a `TranscriptAfter` token over the commit-ordered transcript.
    package let next: String
    /// False when the client's resume segment is gone (the transcript was replaced): delivery restarted from the start.
    package let resumed: Bool
}

package extension MeetingAccessStore {
    func transcriptSegmentExists(_ segmentID: UUID, meetingID: UUID) throws -> Bool {
        try readAccess.read { db in
            try Bool.fetchOne(
                db,
                sql: "SELECT EXISTS(SELECT 1 FROM transcript_segments WHERE id = ? AND meetingId = ?)",
                arguments: [segmentID, meetingID]
            ) == true
        }
    }

    /// Confirmed segments in commit order after `after`, or after the segment `resumeAfter` the client last received.
    /// Reuses `TranscriptAfter`'s read-prefix check, so a replaced or edited transcript throws `TranscriptAfterError.changed`.
    func transcriptStreamPage(meetingID: UUID, after: String?, resumeAfter: UUID?, limit: Int) throws -> TranscriptStreamPage {
        func read() throws -> TranscriptStreamPage {
            try readAccess.read { db in
                _ = try fetchWorkspace(in: db)
                guard try Bool.fetchOne(
                    db,
                    sql: "SELECT EXISTS(SELECT 1 FROM meetings WHERE id = ? AND workspace_id = ?)",
                    arguments: [meetingID, workspaceID]
                ) == true else { throw MeetingAccessError.meetingNotFound }
                let entries = try TextContentAccess.transcriptRows(meetingId: meetingID, order: .committed, in: db)
                    .map(Self.transcriptEntry(from:))
                let resumeIndex = resumeAfter.flatMap { id in entries.firstIndex { $0.id == id } }
                // A fixed generation: a new recording in the same meeting starts a new transcript record but only appends.
                let page = try TranscriptAfter.page(
                    workspaceID: workspaceID, meetingID: meetingID, from: nil, to: nil, generation: "stream",
                    segments: entries, after: after, start: resumeIndex.map { $0 + 1 } ?? 0, limit: limit
                )
                return TranscriptStreamPage(segments: page.segments, next: page.next, resumed: resumeAfter == nil || resumeIndex != nil)
            }
        }
        do {
            return try read()
        } catch TextContentError.incomplete {
            // Same fallback as get_meeting_transcript: ask the app to fetch the bodies that are not on this Mac.
            guard let textResolver else { throw TextContentError.incomplete }
            _ = try textResolver(workspaceID, .init(operation: .transcript, meetingId: meetingID, cursor: nil, limit: limit))
            return try read()
        }
    }
}
