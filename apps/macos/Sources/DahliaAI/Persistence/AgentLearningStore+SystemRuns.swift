import DahliaDomain
import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB

package extension AgentLearningStore {
    typealias SystemRun = AgentSystemRunRecord
    typealias Review = AgentReviewRecord
    typealias Turn = ChatRunRecord
    typealias CommitAuthorization = @Sendable (Database) throws -> Void

    static func systemRunAuthorization(id: String, check: @escaping @Sendable () throws -> Void) -> CommitAuthorization {
        { db in
            try check()
            guard try String.fetchOne(db, sql: "SELECT status FROM agent_system_runs WHERE id=?", arguments: [id]) == "running"
            else { throw CancellationError() }
        }
    }

    static func reviewAuthorization(id: String, check: @escaping @Sendable () throws -> Void) -> CommitAuthorization {
        { db in
            try check()
            guard try AgentReviewRecord.fetchOne(db, key: id)?.status == "running" else { throw CancellationError() }
        }
    }

    func insertSystemRun(_ run: SystemRun, authorize: @Sendable () throws -> Void = {}) throws {
        try dbQueue.write { db in
            try authorize()
            try run.insert(db)
        }
    }

    func systemRun(id: String) async throws -> SystemRun? {
        try await dbQueue.read { try SystemRun.fetchOne($0, key: id) }
    }

    func finishSystemRun(_ run: SystemRun, onlyIfRunning: Bool = false) async throws {
        try await dbQueue.write { db in
            if onlyIfRunning,
               try String.fetchOne(db, sql: "SELECT status FROM agent_system_runs WHERE id=?", arguments: [run.id]) != "running" { return }
            try run.update(db)
        }
    }

    func interruptOptimizers(_ ids: [String]) throws {
        try dbQueue.write { db in
            for id in ids {
                try db.execute(
                    sql: "UPDATE agent_system_runs SET status='interrupted',finishedAt=?,report='' WHERE id=? AND status='running'",
                    arguments: [Date(), id]
                )
            }
        }
    }

    func curatorAnchor(account: String) async throws -> (last: Date?, activity: Date?) {
        try await dbQueue.read { db in
            try (
                Date.fetchOne(db, sql: "SELECT MAX(startedAt) FROM agent_system_runs WHERE accountID=? AND task='curator'", arguments: [account]),
                Date.fetchOne(db, sql: "SELECT MAX(updatedAt) FROM chat_threads WHERE accountID=?", arguments: [account])
            )
        }
    }

    func pruneSystemRuns(before cutoff: Date) async throws {
        try await dbQueue.write { try AgentSystemRunRecord.deleteExpired($0, before: cutoff) }
    }

    func resetCounter(thread: String, column: String, authorize: @Sendable () throws -> Void) throws {
        guard ["memoryTurns", "skillIterations"].contains(column) else { return }
        try dbQueue.write {
            try authorize()
            try $0.execute(sql: "UPDATE chat_threads SET \(column)=0 WHERE id=?", arguments: [thread])
        }
    }

    func cancelDisabledReviews(account: String) async throws {
        try await dbQueue.write { db in
            try db.execute(
                sql: "DELETE FROM jobs_background WHERE indexKind='review' AND targetKey IN (SELECT id FROM agent_reviews WHERE accountID=? AND status='pending') AND ?=0",
                arguments: [account, self.preferences.withDefaults { AgentLearningSettings.reviewEnabled(account, defaults: $0) }]
            )
            try db.execute(
                sql: "UPDATE agent_reviews SET status='cancelled',snapshot='' WHERE accountID=? AND status='pending' AND ?=0",
                arguments: [account, self.preferences.withDefaults { AgentLearningSettings.reviewEnabled(account, defaults: $0) }]
            )
        }
    }

    func nextReview(account: String) async throws -> Review? {
        try await dbQueue.read {
            try AgentReviewRecord.fetchOne(
                $0,
                sql: "SELECT * FROM agent_reviews WHERE accountID=? AND status='pending' ORDER BY createdAt LIMIT 1",
                arguments: [account]
            )
        }
    }

    static let optimizerMessageLimit = 300
    static let optimizerThreadLimit = 50

    /// Upstream `HermesSessionImporter`: each request the user typed, paired with the reply that followed it.
    func recentRequests(account: String, excluding threadID: String) async throws -> [JSONValue] {
        try await dbQueue.read { db in
            let limit = Self.optimizerMessageLimit * 4
            let threads = try String.fetchAll(db, sql: """
            SELECT id FROM chat_threads
            WHERE accountID=? AND id<>? AND scheduleID IS NULL AND agentID IS NULL
                AND id NOT IN (SELECT threadID FROM agent_tasks WHERE threadID IS NOT NULL)
                AND NOT EXISTS (SELECT 1 FROM chat_runs r WHERE r.threadID=chat_threads.id AND r.origin='transcript')
            ORDER BY updatedAt DESC, id DESC LIMIT \(Self.optimizerThreadLimit)
            """, arguments: [account, threadID])
            // Select ordering keys before payloads. Without statistics, SQLite may prefer the narrower thread/seq index
            // and scan trailing notifications, so pin the message-only index.
            let keys = try threads.flatMap { thread in
                try Row.fetchAll(db, sql: """
                SELECT i.id, i.createdAt, i.seq FROM chat_items i INDEXED BY chat_items_requests
                WHERE i.threadID=? AND json_extract(i.data, '$.type') = 'message' AND json_extract(i.data, '$.role') IN ('user', 'assistant')
                ORDER BY i.seq DESC LIMIT ?
                """, arguments: [thread, limit])
            }.map { (id: $0["id"] as UUID, createdAt: $0["createdAt"] as Date, seq: $0["seq"] as Int64) }
                .sorted { ($0.createdAt, $0.seq) > ($1.createdAt, $1.seq) }.prefix(limit)
            guard !keys.isEmpty else { return [] }
            let placeholders = Array(repeating: "?", count: keys.count).joined(separator: ",")
            let selected = try Row.fetchAll(db, sql: """
            SELECT i.id, i.threadID, json_extract(i.data,'$.role') AS role, json_extract(i.data,'$.content') AS content, r.origin
            FROM chat_items i LEFT JOIN chat_runs r ON r.id=i.runID WHERE i.id IN (\(placeholders))
            """, arguments: StatementArguments(keys.map(\.id)))
            let byID = Dictionary(uniqueKeysWithValues: selected.map { ($0["id"] as UUID, $0) })
            let rows = keys.compactMap { byID[$0.id] }
            var pairs: [JSONValue] = []
            // Newest first: the oldest assistant text after a user message, before the next one, is its reply.
            var replies: [String: String] = [:]
            for row in rows {
                let thread: String = row["threadID"]
                let content: String = row["content"] ?? ""
                if row["role"] as String? == "assistant" {
                    replies[thread] = content
                } else if row["origin"] as String? == "user", !content.isEmpty, pairs.count < Self.optimizerMessageLimit {
                    pairs.append(.object(["task_input": .string(content), "assistant_response": .string(replies[thread] ?? "")]))
                    replies[thread] = nil
                } else {
                    replies[thread] = nil
                }
            }
            return pairs
        }
    }
}
