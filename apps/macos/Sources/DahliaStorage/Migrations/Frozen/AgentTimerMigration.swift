import DahliaFoundation
import GRDB

/// Agents' repeating schedules replace the scheduled runs a chat made with `cronjob`. The schedules are discarded; the
/// threads their runs wrote stay as read-only history, marked read since what tracked their unread state goes away.
package enum AgentTimerMigration {
    package static func migrate(in db: Database) throws {
        try db.execute(sql: """
        CREATE TABLE agent_timers (
            id TEXT PRIMARY KEY NOT NULL, agentID TEXT NOT NULL REFERENCES agents(id) ON DELETE CASCADE,
            name TEXT NOT NULL, schedule TEXT NOT NULL, note TEXT NOT NULL, enabled BOOLEAN NOT NULL DEFAULT 1,
            lastFiredAt DATETIME NOT NULL, lastFireDate TEXT, createdAt DATETIME NOT NULL, updatedAt DATETIME NOT NULL
        );
        CREATE INDEX agent_timers_agent ON agent_timers(agentID, createdAt);
        UPDATE chat_runs SET status='interrupted' WHERE origin='schedule' AND status IN ('queued','running','waitingForUser');
        UPDATE chat_threads SET lastSeenSeq=COALESCE((SELECT MAX(seq) FROM chat_items WHERE threadID=chat_threads.id), lastSeenSeq)
            WHERE scheduleID IS NOT NULL;
        DROP TRIGGER IF EXISTS chat_schedule_run_interrupted;
        DROP TABLE IF EXISTS chat_schedule_fires;
        DROP TABLE IF EXISTS chat_schedules;
        """)
    }
}
