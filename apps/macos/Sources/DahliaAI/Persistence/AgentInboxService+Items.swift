import DahliaDomain
import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB

package extension AgentInboxService {
    func items() throws -> [AgentItemRecord] {
        let agentID = agentID
        return try dbQueue.read { try Self.openItems(agentID: agentID, in: $0) }
    }

    static func openItems(agentID: String, limit: Int = -1, in db: Database) throws -> [AgentItemRecord] {
        try AgentItemRecord.fetchAll(
            db, sql: "SELECT * FROM agent_user_inbox WHERE agentID=? AND status='open' ORDER BY createdAt DESC, id DESC LIMIT ?",
            arguments: [agentID, limit]
        )
    }

    /// Indexed and bounded reads only: with the single-connection fallback, an observation fetches on the writer.
    static func panelSnapshot(agentID: String, limit: Int, in db: Database) throws -> PanelSnapshot {
        let items = try openItems(agentID: agentID, limit: limit, in: db)
        let threads = try Dictionary(uniqueKeysWithValues: Row.fetchAll(db, sql: """
        SELECT id, threadID FROM agent_tasks WHERE threadID IS NOT NULL AND id IN (
            SELECT taskID FROM agent_user_inbox WHERE agentID=? AND status='open'
            ORDER BY createdAt DESC, id DESC LIMIT ?
        )
        """, arguments: [agentID, limit]).map { ($0["id"] as String, $0["threadID"] as String) })
        return PanelSnapshot(items: items, taskThreads: threads)
    }

    /// Each agent's open Item count, for the sidebar's rows.
    static func openItemCounts(in db: Database) throws -> [String: Int] {
        try Dictionary(uniqueKeysWithValues: Row.fetchAll(
            db, sql: """
            SELECT id, (SELECT COUNT(*) FROM agent_user_inbox WHERE agentID=agents.id AND status='open') AS count FROM agents
            """
        ).map { ($0["id"], $0["count"]) })
    }

    /// Shows the user a question, a report, or a suggestion. A suggestion the user dismissed in the last 30 days is not
    /// made again. `threadID` ties the Item to that thread's Task, which the panel opens.
    @discardableResult
    func createItem(
        kind: String,
        title: String,
        body: String = "",
        options: [String] = [],
        recommended: Int? = nil,
        threadID: String? = nil,
        meetingEventID: String? = nil,
        now: Date = .now
    ) throws -> AgentItemRecord {
        guard ["question", "report", "suggestion"].contains(kind) else { throw Failure(message: "Make a question, report, or suggestion.") }
        guard let title = title.trimmingCharacters(in: .whitespacesAndNewlines).nilIfBlank.map({ String($0.prefix(Self.titleLimit)) })
        else { throw Failure(message: "An Item needs a title.") }
        let options = Array(options.compactMap {
            $0.trimmingCharacters(in: .whitespacesAndNewlines).nilIfBlank.map { String($0.prefix(Self.fieldLimit)) }
        }.prefix(Self.optionLimit))
        return try dbQueue.write { db in
            if let meetingEventID {
                guard kind == "report" else { throw Failure(message: "Only a report can handle a meeting end.") }
                try AgentEventDelivery.handleMeetingEnd(meetingEventID, agentID: agentID, now: now, in: db)
            }
            let taskID = try threadID.map { thread in
                guard let id = try String.fetchOne(
                    db,
                    sql: "SELECT id FROM agent_tasks WHERE threadID=? AND agentID=?",
                    arguments: [thread, agentID]
                )
                else { throw Failure(message: "That thread is not a task.") }
                return id
            }
            if kind == "suggestion", try Bool.fetchOne(
                db,
                sql: """
                SELECT EXISTS(SELECT 1 FROM agent_user_inbox
                    WHERE agentID=? AND kind='suggestion' AND status='dismissed' AND title=? AND updatedAt>=?)
                """,
                arguments: [agentID, title, now.addingTimeInterval(-Self.dismissalMemory)]
            ) == true {
                throw Failure(message: "The user dismissed this suggestion recently. Do not suggest it again.")
            }
            let item = try AgentItemRecord(
                id: UUID.v7().uuidString, agentID: agentID, kind: kind, status: "open", taskID: taskID,
                title: title, body: String(body.prefix(Self.bodyLimit)), options: Self.text(.array(options.map(JSONValue.string))),
                recommended: recommended.flatMap { options.indices.contains($0) ? $0 : nil }, answer: nil, revision: 1,
                createdAt: now, updatedAt: now
            )
            try item.insert(db)
            return item
        }
    }

    /// The user's answer to the revision they saw. One transaction checks it is still open and current, saves the answer,
    /// and adds the answer event for the Item's agent, so it hears once; an older revision changes nothing.
    @discardableResult
    func answer(itemID: String, revision: Int, answer: String, now: Date = .now) throws -> Bool {
        try settle(itemID: itemID, revision: revision, answer: answer, now: now)
    }

    /// Closes an Item without an answer. A dismissed question still tells its agent, so its thread does not wait for it.
    @discardableResult
    func dismiss(itemID: String, revision: Int, now: Date = .now) throws -> Bool {
        try settle(itemID: itemID, revision: revision, answer: nil, now: now)
    }

    private func settle(itemID: String, revision: Int, answer: String?, now: Date) throws -> Bool {
        try dbQueue.write { db in
            guard var item = try AgentItemRecord.fetchOne(db, key: itemID), item.status == "open",
                  item.revision == revision else { return false }
            let answer = answer?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfBlank.map { String($0.prefix(Self.bodyLimit)) }
            item.answer = answer
            item.status = answer != nil || item.kind == "report" ? "done" : "dismissed"
            item.updatedAt = now
            try item.update(db)
            guard item.kind == "question" || (item.kind == "suggestion" && answer != nil) else { return true }
            let thread = try item.taskID.flatMap { try String.fetchOne(db, sql: "SELECT threadID FROM agent_tasks WHERE id=?", arguments: [$0]) }
            let event = try AgentEventRecord(
                id: UUID.v7().uuidString, agentID: item.agentID, sourceID: nil, key: nil, topic: nil,
                note: String(("User response to \(item.title): " + (answer ?? "dismissed without answering")).prefix(Self.noteLimit)),
                ref: Self.text(.object([
                    "item": .string(item.id),
                    "thread_id": thread.map(JSONValue.string) ?? .null,
                    "answer": answer.map(JSONValue.string) ?? .null,
                    "title": .string(item.title),
                    "dismissed": .bool(answer == nil),
                ])),
                occurredAt: now, taskID: item.taskID, handledAt: nil, createdAt: now
            )
            try event.insert(db)
            return true
        }
    }

    func setPaused(_ paused: Bool) throws {
        try dbQueue.write { try AgentAlwaysOnSettingsRecord(paused: paused).save($0) }
    }

    // MARK: - helpers

    internal static func process(_ eventIDs: [String], agentID: String, taskID: String?, now: Date = .now, in db: Database) throws {
        for id in eventIDs {
            try db.execute(
                sql: """
                UPDATE agent_event_inbox SET handledAt=?, taskID=?
                WHERE id=(SELECT id FROM \(AgentEventDelivery.readyEvents) WHERE id=? AND agentID=? AND occurredAt<=?)
                """,
                arguments: [now, taskID, AgentEventDelivery.transcriptCutoff(now), id, agentID, now]
            )
        }
    }

    internal static func currentSource(_ id: String, revision: Int, in db: Database) throws -> AgentSourceRecord {
        guard let source = try AgentSourceRecord.fetchOne(db, key: id)
        else { throw Failure(message: "Source not found.") }
        guard source.kind == "mcp", source.enabled, source.revision == revision,
              try !packageSourceInactive(source, in: db) else { throw Failure(message: "Source configuration changed.") }
        return source
    }

    internal static func isPaused(in db: Database) throws -> Bool {
        try Bool.fetchOne(db, sql: "SELECT paused FROM agent_always_on_settings WHERE id=1") ?? false
    }

    /// Sorted keys keep a stored value byte-for-byte stable.
    internal static func text(_ value: JSONValue) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return try String(decoding: encoder.encode(value), as: UTF8.self)
    }
}
