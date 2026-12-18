import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB

package extension AgentInboxService {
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
                  let row = try Row.fetchOne(db, sql: "SELECT name, workspace_id FROM meetings WHERE id=?", arguments: [session.meetingId])
            else { return }
            let name: String = row["name"]
            let workspaceID: UUID = row["workspace_id"]
            let meeting = TypeID.encode(session.meetingId, as: .meeting)
            let recording = TypeID.encode(session.id, as: .recording)
            let event = ended ? "meeting.ended" : "meeting.started"
            // TextContentAccess compares segment starts on a millisecond timeline.
            func elapsed(_ seconds: Double) -> Double { (max(0, seconds) * 1000).rounded() / 1000 }
            var reference: [String: JSONValue] = [
                "event": .string(event), "meeting_id": .string(meeting), "recording_id": .string(recording),
                "started_at": .string(session.startedAt.ISO8601Format()),
                "from_elapsed_seconds": .number(elapsed(session.offsetSeconds)),
            ]
            if let endedAt = session.endedAt {
                let duration = session.duration ?? max(0, endedAt.timeIntervalSince(session.startedAt))
                reference["to_elapsed_seconds"] = .number(elapsed(session.offsetSeconds + duration))
            }
            let ref = try Self.text(.object(reference))
            let note = [ended ? L10n.agentMeetingEnd : L10n.agentMeetingStart, name.nilIfBlank ?? meeting].joined(separator: " · ")
            // Duplicate subscriptions for the same agent must not bypass its wait.
            let waiting = Set(sources.filter { $0.sourceOptions.waitForTranscript == true }.map(\.agentID))
            for source in sources {
                if let target = try AgentRecord.fetchOne(db, key: source.agentID)?.settings.workspaceScope?.workspaceID,
                   target != workspaceID { continue }
                var signal = AgentEventRecord(
                    id: UUID.v7().uuidString, agentID: source.agentID, sourceID: source.id, key: "\(event):\(recording)",
                    topic: meeting, note: String(note.prefix(Self.noteLimit)), ref: ref, occurredAt: session.endedAt ?? session.startedAt,
                    createdAt: now
                )
                if ended, session.transcriptionMode == .batch, waiting.contains(source.agentID) {
                    signal.batchSessionID = session.id
                }
                try signal.insert(db, onConflict: .ignore)
            }
        }
    }
}
