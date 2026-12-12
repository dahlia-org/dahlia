import Foundation
import GRDB

enum AgentEventDelivery {
    /// Read batch completion in the same snapshot as delivery. A stopped live draft can look complete.
    /// Bind the one-day cutoff before other arguments. Keep the original reference in source history.
    static let readyEvents = """
    (SELECT e.id, e.agentID, e.sourceID, e.key, e.topic, e.note, e.url, e.occurredAt, e.taskID,
            e.handledAt, e.createdAt, e.batchSessionID,
            CASE WHEN r.id IS NOT NULL AND r.batchCompletedAt IS NULL
                 THEN json_set(e.ref, '$.transcript_timeout', json('true')) ELSE e.ref END AS ref
     FROM agent_event_inbox e LEFT JOIN recording_sessions r ON r.id=e.batchSessionID
     WHERE e.handledAt IS NULL AND r.batchDiscardedAt IS NULL
       AND (r.id IS NULL OR r.batchCompletedAt IS NOT NULL OR e.occurredAt<=?))
    """

    static func transcriptCutoff(_ now: Date) -> Date { now.addingTimeInterval(-86400) }

    /// Consume all copies of this recording's end for this agent in the report's transaction.
    static func handleMeetingEnd(_ id: String, agentID: String, now: Date, in db: Database) throws {
        guard let key = try String.fetchOne(db, sql: """
        SELECT e.key FROM \(readyEvents) e JOIN agent_event_sources s ON s.id=e.sourceID
        WHERE e.id=? AND e.agentID=? AND s.agentID=e.agentID AND s.kind='meeting'
          AND e.occurredAt<=? AND e.key GLOB 'meeting.ended:*'
        """, arguments: [transcriptCutoff(now), id, agentID, now]) else {
            throw AgentInboxService.Failure(message: "Meeting end is no longer pending. Read the inbox again before reporting.")
        }
        try db.execute(sql: """
        UPDATE agent_event_inbox SET handledAt=?
        WHERE agentID=? AND key=? AND handledAt IS NULL
          AND sourceID IN (SELECT id FROM agent_event_sources WHERE agentID=? AND kind='meeting')
        """, arguments: [now, agentID, key, agentID])
    }

    static func retireDiscardedBatches(now: Date, in db: Database) throws {
        try db.execute(sql: """
        UPDATE agent_event_inbox SET handledAt=?
        WHERE handledAt IS NULL AND batchSessionID IS NOT NULL AND EXISTS (
            SELECT 1 FROM recording_sessions WHERE id=agent_event_inbox.batchSessionID AND batchDiscardedAt IS NOT NULL
        )
        """, arguments: [now])
    }
}
