import DahliaDomain
import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB

package extension AgentLearningStore {
    struct ReviewSnapshot: Codable, Sendable {
        package var conversation: String
        package var arguments: [String]
        package var environment: [String: String]

        package init(conversation: String, arguments: [String], environment: [String: String]) {
            self.conversation = conversation
            self.arguments = arguments
            self.environment = environment
        }
    }

    /// The most a review snapshot holds; the rest of the thread waits for the next review.
    static let reviewSnapshotCharacterLimit = 100_000
    /// Failed reviews of the same range before the next review skips it, so one range cannot stop a thread's learning.
    static let reviewFailureLimit = 3

    func enqueueReview(_ run: ChatRunRecord, account: String, launch: ReviewSnapshot) throws -> Bool {
        guard AgentLearningSettings.reviewEnabled(account, defaults: self.preferences),
              run.origin == "user" else { return false }
        // A live Canvas chat is mostly meeting speech, which is not the user's to learn from.
        guard try dbQueue.read({ db in
            try Bool.fetchOne(db, sql: "SELECT EXISTS(SELECT 1 FROM chat_runs WHERE threadID=? AND origin=?)", arguments: [
                run.threadID, "transcript",
            ])
        }) == false else { return false }
        guard let thread = try dbQueue.read({ try ChatThreadRecord.fetchOne($0, key: run.threadID) }), thread.accountID == account else {
            throw AgentLearningText.failure("thread not found")
        }
        guard thread.skillIterations >= AgentLearningSettings.skillInterval(account, defaults: preferences) else { return false }
        let kind = AgentLearningSettings.ReviewKind.skill
        return try dbQueue.write { db -> Bool in
            guard try !Self.hasOpenReview(threadID: run.threadID, kind: kind.rawValue, db: db) else { return false }
            let skipped = try Self.skipRepeatedlyFailedRange(threadID: run.threadID, kind: kind, db: db)
            guard let range = try Self.reviewConversation(
                threadID: run.threadID, after: Self.reviewedSequence(run.threadID, kind, db), db: db
            ) else { return skipped }
            let snapshot = ReviewSnapshot(
                conversation: range.conversation, arguments: launch.arguments, environment: launch.environment
            )
            let effort = AgentLearningSettings.reviewEffort(account, kind: kind, defaults: self.preferences)
            var review = try AgentReviewRecord(
                id: UUID.v7().uuidString, accountID: account, threadID: run.threadID, kind: kind.rawValue,
                snapshot: AgentLearningText.json(snapshot), effort: effort,
                status: "pending", createdAt: .now
            )
            review.throughSeq = range.throughSeq
            // A range the limit cut short keeps its count, so the next user run queues the rest.
            if try Self.queueReview(review, db: db), range.isComplete {
                try db.execute(sql: "UPDATE chat_threads SET \(kind.counterColumn)=0 WHERE id=?", arguments: [run.threadID])
            }
            return skipped
        }
    }

    /// Exclude memory payloads before truncating or serializing legacy tool activity.
    static func reviewConversation(
        threadID: String,
        after position: Int64,
        through: Int64? = nil,
        limit: Int = reviewSnapshotCharacterLimit,
        db: Database
    ) throws -> (conversation: String, throughSeq: Int64, isComplete: Bool)? {
        let rows = try Row.fetchCursor(db, sql: """
        SELECT i.seq, r.origin, CASE
            WHEN \(ChatItemRecord.privateMemoryPredicate(dataColumn: "i.data")) THEN NULL
            WHEN json_extract(i.data, '$.type') = 'tool_call' AND json_extract(i.data, '$.name') IN ('read','ls','write','edit')
                THEN json_remove(i.data, '$.arguments')
            ELSE i.data END AS data
        FROM chat_items i LEFT JOIN chat_runs r ON r.id=i.runID
        WHERE i.threadID=? AND i.seq>? AND (? IS NULL OR i.seq<=?) ORDER BY i.seq
        """, arguments: [threadID, position, through, through])
        var items: [String] = []
        var used = 0
        var throughSeq: Int64?
        var isComplete = true
        while let row = try rows.next() {
            let origin: String? = row["origin"]
            let seq: Int64 = row["seq"]
            guard var data: String = row["data"] else {
                throughSeq = seq
                continue
            }
            let fits = used + data.count <= limit
            guard fits || items.isEmpty else {
                isComplete = false
                break
            }
            // An item longer than the whole limit is cut, so the position can still move past it.
            if !fits { data = String(data.prefix(limit)) }
            items.append("<item seq=\"\(seq)\" source=\"\(origin == "user" ? "user-conversation" : "machine-or-unknown")\">\n\(data)\n</item>")
            used += data.count
            throughSeq = seq
            if !fits {
                isComplete = try rows.next() == nil
                break
            }
        }
        guard !items.isEmpty else { return nil }
        return throughSeq.map { (items.joined(separator: "\n"), $0, isComplete) }
    }

    static func reviewedSequence(_ threadID: String, _ kind: AgentLearningSettings.ReviewKind, _ db: Database) throws -> Int64 {
        try Int64.fetchOne(db, sql: "SELECT \(kind.positionColumn) FROM chat_threads WHERE id=?", arguments: [threadID]) ?? -1
    }

    /// Moves past the range after `reviewFailureLimit` failed reviews of it; failures never move the position themselves.
    private static func skipRepeatedlyFailedRange(threadID: String, kind: AgentLearningSettings.ReviewKind, db: Database) throws -> Bool {
        let position = try reviewedSequence(threadID, kind, db)
        // Endpoints can grow between retries. Only the third-largest endpoint has three failed exposures behind it.
        let through = try Int64.fetchOne(db, sql: """
        SELECT throughSeq FROM agent_reviews
        WHERE threadID=? AND kind=? AND status='failed' AND throughSeq>?
        ORDER BY throughSeq DESC LIMIT 1 OFFSET ?
        """, arguments: [threadID, kind.rawValue, position, reviewFailureLimit - 1])
        guard let through else { return false }
        try db.execute(sql: "UPDATE chat_threads SET \(kind.positionColumn)=? WHERE id=?", arguments: [through, threadID])
        return true
    }

    private static func hasOpenReview(threadID: String, kind: String, db: Database) throws -> Bool {
        try Bool.fetchOne(
            db, sql: "SELECT EXISTS(SELECT 1 FROM agent_reviews WHERE threadID=? AND kind=? AND status IN ('pending','running'))",
            arguments: [threadID, kind]
        ) ?? false
    }

    /// At most one pending snapshot of each kind per thread; never replace a running review.
    static func queueReview(_ review: AgentReviewRecord, db: Database) throws -> Bool {
        let pending = try Bool.fetchOne(
            db, sql: "SELECT EXISTS(SELECT 1 FROM agent_reviews WHERE threadID=? AND kind=? AND status='pending')",
            arguments: [review.threadID, review.kind]
        ) ?? false
        guard !pending else { return false }
        try review.insert(db)
        try db.execute(
            sql: "INSERT INTO jobs_background(indexKind,targetKind,targetKey,availableAt,updatedAt) VALUES('review','agentReview',?,?,?)",
            arguments: [review.id, Date(), Date()]
        )
        return true
    }

    /// The kind a queued review still has after the account's switches, or nil when nothing of it remains.
    static func effectiveReviewKind(_ kind: String, account: String, preferences: PreferencesAccess = PreferencesAccess()) -> String? {
        kind != "memory" && AgentLearningSettings.skillReviewEnabled(account, defaults: preferences) ? "skill" : nil
    }

}
