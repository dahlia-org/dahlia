import DahliaFoundation
import GRDB

/// Keep an explicit finish pending across cancellation and recovery; old finished Tasks never opt in.
package enum AgentTaskSettlementMigration {
    package static func migrate(in db: Database) throws {
        try db.execute(sql: """
        CREATE TABLE chat_settled_state (id INTEGER PRIMARY KEY CHECK (id = 1), revision INTEGER NOT NULL);
        INSERT INTO chat_settled_state VALUES (1, 0);
        CREATE TRIGGER chat_settled_insert AFTER INSERT ON chat_threads WHEN NEW.settledAt IS NOT NULL
        BEGIN UPDATE chat_settled_state SET revision = revision + 1 WHERE id = 1; END;
        CREATE TRIGGER chat_settled_delete AFTER DELETE ON chat_threads WHEN OLD.settledAt IS NOT NULL
        BEGIN UPDATE chat_settled_state SET revision = revision + 1 WHERE id = 1; END;
        CREATE TRIGGER chat_settled_move AFTER UPDATE OF settledAt ON chat_threads
        WHEN (OLD.settledAt IS NULL) <> (NEW.settledAt IS NULL)
        BEGIN UPDATE chat_settled_state SET revision = revision + 1 WHERE id = 1; END;
        CREATE TRIGGER agent_tasks_settle_thread AFTER UPDATE OF status, settleRequestedAt ON agent_tasks
        WHEN NEW.settleRequestedAt IS NOT NULL AND NEW.status <> 'active'
            AND NOT EXISTS (SELECT 1 FROM chat_runs WHERE threadID = NEW.threadID AND status IN ('queued', 'running', 'waitingForUser'))
        BEGIN
            UPDATE chat_threads SET settledAt = COALESCE(settledAt, NEW.settleRequestedAt) WHERE id = NEW.threadID;
            UPDATE agent_tasks SET settleRequestedAt = NULL WHERE id = NEW.id;
        END;
        CREATE TRIGGER chat_runs_settle_finished_task AFTER UPDATE OF status ON chat_runs
        WHEN NEW.status IN ('completed', 'failed', 'interrupted') AND NEW.status <> OLD.status
        BEGIN
            UPDATE agent_tasks SET settleRequestedAt = settleRequestedAt
                WHERE threadID = NEW.threadID AND settleRequestedAt IS NOT NULL;
        END;
        -- New work supersedes the earlier finish, even when an older queued run ends afterwards.
        CREATE TRIGGER chat_runs_cancel_task_settlement AFTER INSERT ON chat_runs
        WHEN NEW.origin <> 'restart' BEGIN
            UPDATE agent_tasks SET settleRequestedAt = NULL, settleRequestID = NULL WHERE threadID = NEW.threadID;
        END;
        """)
    }
}
