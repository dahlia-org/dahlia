import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB

package extension AgentInboxService {
    /// Consume all copies of this recording's end for this agent in the report's transaction.
    internal static func handleMeetingEnd(_ id: String, agentID: String, now: Date, in db: Database) throws {
        guard let key = try String.fetchOne(db, sql: """
        SELECT e.key FROM agent_event_inbox e JOIN agent_event_sources s ON s.id=e.sourceID
        WHERE e.id=? AND e.agentID=? AND s.agentID=e.agentID AND s.kind='meeting'
          AND e.handledAt IS NULL AND e.occurredAt<=? AND e.key GLOB 'meeting.ended:*'
        """, arguments: [id, agentID, now]) else {
            throw Failure(message: "Meeting end is no longer pending. Read the inbox again before reporting.")
        }
        try db.execute(sql: """
        UPDATE agent_event_inbox SET handledAt=?
        WHERE agentID=? AND key=? AND handledAt IS NULL
          AND sourceID IN (SELECT id FROM agent_event_sources WHERE agentID=? AND kind='meeting')
        """, arguments: [now, agentID, key, agentID])
    }

    /// Called after capture starts and again after the session is durably saved, including a successful retry.
    func recordMeetingEvent(_ session: RecordingSessionRecord, now: Date = .now) async throws {
        try await dbQueue.write { db in
            guard try !Self.isPaused(in: db) else { return }
            let ended = session.endedAt != nil
            let sources = try AgentSourceRecord.fetchAll(db, sql: """
            SELECT * FROM agent_event_sources WHERE kind='meeting' AND enabled=1 AND createdAt<=?
            """, arguments: [now]).filter {
                let options = $0.sourceOptions
                return ended ? options.meetingEnded == true : options.meetingStarted == true
            }
            guard !sources.isEmpty,
                  let name = try String.fetchOne(db, sql: "SELECT name FROM meetings WHERE id=?", arguments: [session.meetingId])
            else { return }
            let meeting = TypeID.encode(session.meetingId, as: .meeting)
            let recording = TypeID.encode(session.id, as: .recording)
            let event = ended ? "meeting.ended" : "meeting.started"
            var reference: [String: JSONValue] = [
                "event": .string(event), "meeting_id": .string(meeting), "recording_id": .string(recording),
                "started_at": .string(session.startedAt.ISO8601Format()),
                "from_elapsed_seconds": .number(session.offsetSeconds),
            ]
            if let endedAt = session.endedAt {
                let duration = session.duration ?? max(0, endedAt.timeIntervalSince(session.startedAt))
                reference["to_elapsed_seconds"] = .number(session.offsetSeconds + duration)
            }
            let ref = try Self.text(.object(reference))
            let note = [ended ? L10n.agentMeetingEnd : L10n.agentMeetingStart, name.nilIfBlank ?? meeting].joined(separator: " · ")
            for source in sources {
                try AgentEventRecord(
                    id: UUID.v7().uuidString, agentID: source.agentID, sourceID: source.id, key: "\(event):\(recording)",
                    topic: meeting, note: String(note.prefix(Self.noteLimit)), ref: ref, occurredAt: session.endedAt ?? session.startedAt,
                    createdAt: now
                ).insert(db, onConflict: .ignore)
            }
        }
    }
}
