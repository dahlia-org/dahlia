import DahliaDomain
import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB

/// Durable review, Optimizer and Curator history, independent of the running chat process.
package struct AgentLearningStore: Sendable {
    let dbQueue: any WriteDatabase
    let preferences: PreferencesAccess

    package init(database: any WriteDatabase, preferences: PreferencesAccess = PreferencesAccess()) {
        dbQueue = database
        self.preferences = preferences
    }

    @concurrent
    package func recoverInterruptedWork() async throws -> [AgentReviewRecord] {
        try await self.dbQueue.write { db in
            try db.execute(sql: "UPDATE agent_reviews SET status='interrupted' WHERE status='running'")
            try db.execute(sql: "UPDATE agent_system_runs SET status='interrupted',finishedAt=? WHERE status='running'", arguments: [Date()])
            try db
                .execute(
                    sql: "DELETE FROM jobs_background WHERE indexKind='review' AND targetKey IN (SELECT id FROM agent_reviews WHERE status='interrupted')"
                )
        }
        return try await self.dbQueue.read {
            try AgentReviewRecord.fetchAll(
                $0,
                sql: "SELECT * FROM agent_reviews WHERE status='interrupted' AND notified=0 AND snapshot<>''"
            )
        }
    }

    @concurrent
    package func systemRuns(account: String, limits: [String: Int]) async throws -> [String: [AgentSystemRunRecord]] {
        try await dbQueue.read { db in
            var rows: [String: [AgentSystemRunRecord]] = [:]
            for (task, limit) in limits {
                rows[task] = try Self.fetchRuns(db, account: account, task: task, limit: limit + 1)
            }
            return rows
        }
    }

    package static func fetchRuns(_ db: Database, account: String, task: String, limit: Int) throws -> [AgentSystemRunRecord] {
        try AgentSystemRunRecord.fetchAll(
            db,
            sql: "SELECT * FROM agent_system_runs WHERE accountID=? AND task=? ORDER BY startedAt DESC, id DESC LIMIT ?",
            arguments: [account, task, limit]
        )
    }

    /// Older queued combined reviews retain their snapshot, with one job for each independent model setting.
    package func splitCombinedReview(_ job: AgentReviewRecord) throws {
        try dbQueue.write { db in
            guard try String.fetchOne(db, sql: "SELECT status FROM agent_reviews WHERE id=?", arguments: [job.id]) == "pending" else { return }
            for kind in AgentLearningSettings.ReviewKind.allCases {
                var split = job
                split.id = UUID.v7().uuidString
                split.kind = kind.rawValue
                split.model = nil
                split.effort = self.preferences.withDefaults { AgentLearningSettings.reviewEffort(job.accountID, kind: kind, defaults: $0) }
                _ = try Self.queueReview(split, db: db)
            }
            try AgentReviewRecord.deleteOne(db, key: job.id)
        }
    }

    /// Rebuild memory input at the claim boundary, including snapshots queued before user-origin filtering existed.
    /// The durable item range supplies provenance; text inside an old snapshot is never trusted to supply it.
    package func claimReview(_ candidate: AgentReviewRecord, kind: String) throws -> AgentReviewRecord? {
        try dbQueue.write { db in
            guard var job = try AgentReviewRecord.fetchOne(db, key: candidate.id), job.status == "pending" else { return nil }
            if kind == "memory" {
                var snapshot = try JSONDecoder().decode(Self.ReviewSnapshot.self, from: Data(job.snapshot.utf8))
                let range = try Self.reviewConversation(
                    threadID: job.threadID, after: Self.reviewedSequence(job.threadID, .memory, db),
                    through: job.throughSeq, userOnly: true, db: db
                )
                snapshot.conversation = range?.conversation ?? ""
                job.snapshot = try AgentLearningText.json(snapshot)
                job.throughSeq = range?.throughSeq ?? job.throughSeq
            }
            job.kind = kind
            job.status = "running"
            try job.update(db)
            return job
        }
    }

    package func finishReview(_ job: AgentReviewRecord, status: String) async throws -> Bool {
        try await dbQueue.write { db in
            let hasChanges = try Bool
                .fetchOne(db, sql: "SELECT EXISTS(SELECT 1 FROM agent_learning_changes WHERE reviewID=?)", arguments: [job.id]) ?? false
            let notified = try Bool.fetchOne(db, sql: "SELECT notified FROM agent_reviews WHERE id=?", arguments: [job.id]) ?? false
            if hasChanges, !notified {
                let first = try Int.fetchOne(
                    db,
                    sql: "SELECT COUNT(*) FROM agent_reviews WHERE accountID=? AND notified=1",
                    arguments: [job.accountID]
                ) == 0
                let content = L10n.agentLearningUpdated + (first ? "\n" + L10n.agentLearningDefaultHelp : "")
                try ChatItemWriteStore.append(
                    [.object(["type": .string("thread_notification"), "content": .string(content), "review_id": .string(job.id)])],
                    threadID: job.threadID,
                    inferRunID: false,
                    in: db
                )
                try db.execute(sql: "UPDATE agent_reviews SET notified=1 WHERE id=?", arguments: [job.id])
            }
            try db.execute(sql: "UPDATE agent_reviews SET status=?,snapshot='' WHERE id=?", arguments: [status, job.id])
            // Only a completed review moves its kind's position; the next review rereads an interrupted or failed range.
            if status == "completed", let through = job.throughSeq, let kind = AgentLearningSettings.ReviewKind(rawValue: job.kind) {
                try db.execute(
                    sql: "UPDATE chat_threads SET \(kind.positionColumn)=MAX(\(kind.positionColumn), ?) WHERE id=?",
                    arguments: [through, job.threadID]
                )
            }
            let changes = try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM agent_learning_changes WHERE reviewID=?", arguments: [job.id]) ?? 0
            let task = switch job.kind {
            case "memory": "memoryReview"
            case "skill": "skillReview"
            default: "review"
            }
            try AgentSystemRunRecord(
                id: UUID.v7().uuidString, accountID: job.accountID, task: task, status: status,
                summary: L10n.agentSystemRunReviewSummary(kind: job.kind, changes: changes), report: "",
                startedAt: job.createdAt, finishedAt: .now
            ).insert(db)
            try db.execute(sql: "DELETE FROM jobs_background WHERE indexKind='review' AND targetKey=?", arguments: [job.id])
            return hasChanges && !notified
        }
    }

}
