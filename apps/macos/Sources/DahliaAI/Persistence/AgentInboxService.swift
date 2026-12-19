import DahliaDomain
import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB

/// The agents' inboxes, and the only owner of their event, Task, and Item state. Intake, an agent, and the user reach it
/// only through these methods. The native side sets `Caller` and `agentID` from the Pi session that made the call,
/// never from what the model says it is.
package struct AgentInboxService: Sendable {
    package enum Caller: Sendable, Equatable {
        case intake(sourceID: String, revision: Int = 1)
    }

    package struct IntakeItem: Sendable, Equatable {
        package var key: String
        package var topic: String?
        package var note: String
        package var ref: JSONValue?
        /// The link intake saw for the item; kept only when it matches the provider link for this key in this run.
        package var url: String?
        package var occurredAt: Date?
        /// Used only to enforce the source allowlist; never persisted.
        package var sender: String?
        package init(
            key: String,
            topic: String? = nil,
            note: String,
            ref: JSONValue? = nil,
            url: String? = nil,
            occurredAt: Date? = nil,
            sender: String? = nil
        ) {
            self.key = key
            self.topic = topic
            self.note = note
            self.ref = ref
            self.url = url
            self.occurredAt = occurredAt
            self.sender = sender
        }
    }

    package struct Failure: Error, LocalizedError, Equatable {
        package let message: String
        package var errorDescription: String? { message }
        package init(message: String) { self.message = message }
    }

    package static let titleLimit = 140
    package static let bodyLimit = 4000
    package static let optionLimit = 5
    package static let dismissalMemory: TimeInterval = 30 * 86400

    let dbQueue: any WriteDatabase
    /// The agent whose sources, events, Tasks, and Items these methods read and write. Methods that name a Source, Task,
    /// or Item by its ID, and the app's housekeeping, use none.
    package var agentID = ""

    package init(dbQueue: any WriteDatabase, agentID: String = "") { self.dbQueue = dbQueue
        self.agentID = agentID
    }

    // MARK: - intake

    package static let noteLimit = 500
    package static let fieldLimit = 300
    package static let refLimit = 4096

    package static func items(from payload: JSONValue) throws -> [IntakeItem] {
        guard let rows = payload.objectValue?["items"]?.arrayValue, rows.count <= 100 else {
            throw Failure(message: "Pass at most 100 items as an array.")
        }
        return try rows.map { row in
            let fields = row.objectValue ?? [:]
            func text(_ key: String, _ limit: Int = fieldLimit) -> String? {
                fields[key]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfBlank.map { String($0.prefix(limit)) }
            }
            guard let key = text("key"), let note = text("note", noteLimit) else { throw Failure(message: "Every event needs key and note.") }
            let ref = fields["ref"].flatMap { $0 == .null ? nil : $0 }
            if let ref, try Self.text(ref).utf8.count > refLimit { throw Failure(message: "ref is too large.") }
            return IntakeItem(
                key: key,
                topic: text("topic"),
                note: note,
                ref: ref,
                url: text("url"),
                occurredAt: text("occurred_at").flatMap { try? Date($0, strategy: .iso8601) },
                sender: text("sender")
            )
        }
    }

    /// Enabled Sources whose interval has passed since they last read successfully, oldest first.
    package func dueSources(now: Date = .now) throws -> [AgentSourceRecord] {
        try dbQueue.read { db in
            try AgentSourceRecord.fetchAll(
                db,
                sql: "SELECT * FROM agent_event_sources WHERE enabled=1 AND kind='mcp' ORDER BY COALESCE(lastIntakeAt, createdAt), id"
            ).filter { try !Self.packageSourceInactive($0, in: db) }
        }.filter { ($0.lastIntakeAt ?? .distantPast).addingTimeInterval(Double($0.intervalMinutes) * 60) <= now }
    }

    package func sources() throws -> [AgentSourceRecord] {
        try dbQueue.read { db in
            try AgentSourceRecord.fetchAll(
                db,
                sql: "SELECT * FROM agent_event_sources WHERE agentID=? ORDER BY createdAt, id", arguments: [agentID]
            ).map { try Self.effectiveSource($0, in: db) }
        }
    }

    package func source(_ id: String) throws -> AgentSourceRecord? {
        try dbQueue.read { db in
            try AgentSourceRecord.fetchOne(db, key: id).map { try Self.effectiveSource($0, in: db) }
        }
    }

    static func effectiveSource(_ source: AgentSourceRecord, in db: Database) throws -> AgentSourceRecord {
        try AgentRecord.fetchOne(db, key: source.agentID)?.settings.effectivePackageSource(source) ?? source
    }

    static func packageSourceInactive(_ source: AgentSourceRecord, in db: Database) throws -> Bool {
        try AgentRecord.fetchOne(db, key: source.agentID)?.settings.isPackageSourceInactive(source) ?? false
    }

    package func hasCalendarSource() throws -> Bool {
        try dbQueue.read { try Bool.fetchOne($0, sql: "SELECT EXISTS(SELECT 1 FROM agent_event_sources WHERE kind='calendar')") ?? false }
    }

    static func validateSource(_ source: AgentSourceRecord) throws {
        guard ["mcp", "calendar", "meeting"].contains(source.kind), source.intervalMinutes >= 5 else {
            throw Failure(message: "A source reads at most every 5 minutes.")
        }
        if source.kind == "calendar" {
            let options = source.sourceOptions
            guard source.dailyAt != nil || source.leadHours != nil || options.weeklyAt != nil,
                  source.dailyAt.map({ Self.dailyComponents($0) != nil }) ?? true,
                  options.weeklyAt.map({ Self.dailyComponents($0) != nil && (1 ... 7).contains(options.weekday ?? 0) }) ?? true,
                  source.leadHours.map({ $0.isFinite && $0 > 0 && $0 < 168 }) ?? true else {
                throw Failure(message: L10n.agentCalendarInvalidSchedule)
            }
        } else if source.kind == "meeting" {
            let options = source.sourceOptions
            guard options.meetingStarted == true || options.meetingEnded == true else {
                throw Failure(message: L10n.agentMeetingChooseEvent)
            }
        }
        guard !source.lacksSlackChannels else { throw Failure(message: L10n.agentSlackAllNeedsChannels) }
    }

    package func saveSource(_ source: AgentSourceRecord, now: Date = .now) throws {
        try Self.validateSource(source)
        try dbQueue.write { db in
            var source = source
            if source.enabled, try Self.packageSourceInactive(source, in: db) {
                throw Failure(message: L10n.agentPackageSourceInactive)
            }
            let previous = try AgentSourceRecord.fetchOne(db, key: source.id)
            if let previous {
                guard previous.agentID == source.agentID, previous.kind == source.kind, previous.server == source.server,
                      previous.connectionID == source.connectionID else {
                    throw Failure(message: "Create a new Source to use another server.")
                }
                source.revision = previous.revision + 1
                source.cursor = previous.cursor
                source.lastIntakeAt = previous.lastIntakeAt
                source.lastReadCount = previous.lastReadCount
                source.lastRecordedCount = previous.lastRecordedCount
                source.createdAt = previous.createdAt
            } else {
                source.revision = 1
            }
            try source.save(db)
            if source.kind == "calendar" {
                // Discard legacy reservations at the edit, even if always-on stays paused past their due time.
                try db.execute(
                    sql: "DELETE FROM agent_event_inbox WHERE sourceID=? AND handledAt IS NULL AND occurredAt>?",
                    arguments: [source.id, now]
                )
            }
        }
    }

    /// Deleting a Source removes the events it recorded and its intake thread.
    package func deleteSource(id: String) throws {
        try dbQueue.write {
            try $0.execute(sql: "DELETE FROM chat_threads WHERE id=?", arguments: [id])
            try $0.execute(sql: "DELETE FROM agent_event_sources WHERE id=?", arguments: [id])
        }
    }

    package nonisolated static func intakeContext(threadID: String, in db: any ReadDatabase) -> ChatIntakeContext? {
        try? db.read {
            guard let source = try AgentSourceRecord.fetchOne($0, key: threadID),
                  let agent = try AgentRecord.fetchOne($0, key: source.agentID) else { return nil }
            return ChatIntakeContext(agent: agent, sourceName: source.name)
        }
    }

    /// The read-only thread for a source, with a fresh Pi session on every run and no ordinary history entry.
    package static func intakeThread(_ source: AgentSourceRecord, now: Date, in db: Database) throws -> String {
        guard let current = try AgentSourceRecord.fetchOne(db, key: source.id),
              current.kind == "mcp", current.revision == source.revision, current.agentID == source.agentID
        else { throw Failure(message: "Source configuration changed.") }
        let title = "intake-" + AgentDirectoryName.make(for: current.name, taken: [])
        if var thread = try ChatThreadRecord.fetchOne(db, key: source.id) {
            if thread.title != title {
                thread.title = title
                try thread.update(db)
            }
        } else {
            try ChatThreadRecord(
                id: source.id, accountID: AppAccount.key, title: title, createdAt: now, updatedAt: now, agentID: source.agentID
            ).insert(db)
        }
        return source.id
    }

    /// The most recently recorded signals for the side panel.
    package func recentEvents(limit: Int = 50) throws -> [AgentEventRecord] {
        try dbQueue.read {
            try AgentEventRecord.fetchAll(
                $0,
                sql: "SELECT * FROM agent_event_inbox WHERE agentID=? ORDER BY createdAt DESC, id DESC LIMIT ?",
                arguments: [agentID, limit]
            )
        }
    }

    package func isPaused() throws -> Bool {
        try dbQueue.read { try Self.isPaused(in: $0) }
    }

    /// Whether a sender passes the Source's senders and domains; with neither, every sender does.
    package nonisolated static func allows(_ sender: String?, senders: Set<String>, domains: [String]) -> Bool {
        let sender = sender?.lowercased() ?? ""
        if senders.isEmpty, domains.isEmpty { return true }
        if senders.contains(sender) { return true }
        guard let at = sender.lastIndex(of: "@") else { return false }
        let domain = sender[sender.index(after: at)...].trimmingCharacters(in: CharacterSet(charactersIn: "> "))
        return domains.contains { domain == $0 || domain.hasSuffix("." + $0) }
    }

    /// Records selected signals. Duplicates keep their first row; blocked senders leave no row.
    @discardableResult
    package func record(
        _ items: [IntakeItem],
        caller: Caller,
        remaining: Int = 20,
        sourceURLs: [String: URL] = [:],
        now: Date = .now
    ) throws -> [String: String] {
        guard case let .intake(sourceID, revision) = caller else { throw Failure(message: "Only an intake run records items.") }
        return try dbQueue.write { db in
            let source = try Self.currentSource(sourceID, revision: revision, in: db)
            let allowed = try Set(JSONDecoder().decode([String].self, from: Data(source.allowedSenders.utf8)).map { $0.lowercased() })
            let domains = source.sourceOptions.allowedDomains ?? []
            var statuses: [String: String] = [:]
            var inserted = 0
            for item in items {
                if statuses[item.key] == "recorded" { continue }
                if try Bool.fetchOne(
                    db,
                    sql: "SELECT EXISTS(SELECT 1 FROM agent_event_inbox WHERE sourceID=? AND key=?)",
                    arguments: [sourceID, item.key]
                ) == true {
                    statuses[item.key] = "duplicate"
                    continue
                }
                guard Self.allows(item.sender, senders: allowed, domains: domains) else {
                    statuses[item.key] = "blocked"
                    continue
                }
                guard inserted < min(20, max(0, remaining)) else {
                    statuses[item.key] = "limit"
                    continue
                }
                // The observed link must belong to this item; a supplied hint cannot point to another observed message.
                let url = sourceURLs[item.key].flatMap { item.url == nil || item.url == $0.absoluteString ? $0 : nil }
                let event = try AgentEventRecord(
                    id: UUID.v7().uuidString, agentID: source.agentID, sourceID: sourceID, key: item.key, topic: item.topic,
                    note: String(item.note.prefix(Self.noteLimit)), ref: item.ref.map(Self.text), occurredAt: min(item.occurredAt ?? now, now),
                    taskID: nil, handledAt: nil, createdAt: now, url: url?.absoluteString
                )
                try event.insert(db, onConflict: .ignore)
                if db.changesCount == 1 { inserted += 1 }
                statuses[item.key] = db.changesCount == 1 ? "recorded" : "duplicate"
            }
            return statuses
        }
    }

    /// The range a first read starts from.
    package static func intakeFloor(_ now: Date) -> String {
        ISO8601DateFormatter().string(from: now.addingTimeInterval(-86400))
    }

    /// Pins the bootstrap range before the first read, so caps, failures, and crashes all retry the same lower bound.
    package func intakeLowerBound(sourceID: String, revision: Int, now: Date) throws -> String {
        try dbQueue.write { db in
            var source = try Self.currentSource(sourceID, revision: revision, in: db)
            if let cursor = source.cursor { return cursor }
            let lowerBound = Self.intakeFloor(now)
            source.cursor = lowerBound
            try source.update(db)
            return lowerBound
        }
    }

    /// Successful selection need not record every read item. At the cap the next run rereads the pinned range.
    @discardableResult
    package func commitIntake(
        sourceID: String,
        revision: Int = 1,
        cursor: String?,
        readCount: Int = 0,
        recordedCount: Int = 0,
        limitReached: Bool = false,
        now: Date = .now
    ) throws -> Bool {
        try dbQueue.write { db in
            var source = try Self.currentSource(sourceID, revision: revision, in: db)
            if !limitReached { source.cursor = cursor }
            source.lastReadCount = readCount
            source.lastRecordedCount = recordedCount
            source.lastIntakeAt = now
            source.updatedAt = now
            try source.update(db)
            return !limitReached
        }
    }

    // MARK: - The agent

    /// The agent's events nobody decided on yet, oldest first, its open Tasks, and its Items the user has not closed:
    /// what `inbox_read` shows it.
    package func inbox(now: Date = .now) throws -> (events: [AgentEventRecord], tasks: [AgentTaskRecord], items: [AgentItemRecord]) {
        try dbQueue.read { db in
            try (
                AgentEventRecord.fetchAll(
                    db, sql: """
                    SELECT * FROM \(AgentEventDelivery.readyEvents) WHERE agentID=? AND occurredAt<=? ORDER BY occurredAt, id LIMIT 50
                    """, arguments: [AgentEventDelivery.transcriptCutoff(now), agentID, now]
                ),
                AgentTaskRecord.fetchAll(
                    db, sql: "SELECT * FROM agent_tasks WHERE agentID=? AND status='active' ORDER BY updatedAt DESC LIMIT 30",
                    arguments: [agentID]
                ),
                AgentItemRecord.fetchAll(
                    db, sql: "SELECT * FROM agent_user_inbox WHERE agentID=? AND status='open' ORDER BY createdAt DESC LIMIT 30",
                    arguments: [agentID]
                )
            )
        }
    }

    package func hasUndecidedEvents(now: Date = .now) throws -> Bool {
        try dbQueue.read {
            try Bool.fetchOne(
                $0,
                sql: "SELECT EXISTS(SELECT 1 FROM \(AgentEventDelivery.readyEvents) WHERE agentID=? AND occurredAt<=?)",
                arguments: [AgentEventDelivery.transcriptCutoff(now), agentID, now]
            )
                ?? false
        }
    }

    /// The agents with events nobody decided on, for Dahlia to tell each one.
    package func agentsWithUndecidedEvents(now: Date = .now) throws -> [String] {
        try dbQueue.read {
            try String.fetchAll($0, sql: """
            SELECT DISTINCT agentID FROM \(AgentEventDelivery.readyEvents) WHERE occurredAt<=? ORDER BY agentID
            """, arguments: [AgentEventDelivery.transcriptCutoff(now), now])
        }
    }

    /// Topic matches are hints only; the agent decides whether to hand the event to that thread.
    package func relatedThreads(for events: [AgentEventRecord]) throws -> [String: [String]] {
        try dbQueue.read { db in
            var result: [String: [String]] = [:]
            for event in events {
                guard let topic = event.topic else { continue }
                result[event.id] = try String.fetchAll(db, sql: """
                SELECT DISTINCT t.threadID FROM agent_tasks t JOIN agent_event_inbox e ON e.taskID=t.id
                WHERE t.agentID=? AND t.status='active' AND t.threadID IS NOT NULL AND e.topic=? AND e.sourceID IS ?
                ORDER BY t.threadID
                """, arguments: [agentID, topic, event.sourceID])
            }
            return result
        }
    }

    /// The agent's undecided events by ID, to hand to a thread; an ID that is not one of them is an error the model sees.
    package func undecidedEvents(_ ids: [String]) throws -> [AgentEventRecord] {
        try dbQueue.read { db in
            let now = Date.now
            return try ids.map { id in
                guard let event = try AgentEventRecord.fetchOne(
                    db, sql: "SELECT * FROM \(AgentEventDelivery.readyEvents) WHERE id=? AND agentID=? AND occurredAt<=?",
                    arguments: [AgentEventDelivery.transcriptCutoff(now), id, agentID, now]
                )
                else { throw Failure(message: "Event \(id) is not waiting for a decision.") }
                return event
            }
        }
    }

    // Makes a thread the agent launched into its Task, and marks the events it was handed as gone to it.
}
