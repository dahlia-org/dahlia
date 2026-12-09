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
        package var memoryPrompt: String?

        package init(conversation: String, arguments: [String], environment: [String: String], memoryPrompt: String?) {
            self.conversation = conversation
            self.arguments = arguments
            self.environment = environment
            self.memoryPrompt = memoryPrompt
        }

        package func launchArguments(memoryEnabled: Bool) -> [String] {
            arguments + (memoryEnabled ? memoryPrompt.map { ["--append-system-prompt", $0] } ?? [] : [])
        }
    }

    /// The most a review snapshot holds; the rest of the thread waits for the next review.
    static let reviewSnapshotCharacterLimit = 100_000
    /// Failed reviews of the same range before the next review skips it, so one range cannot stop a thread's learning.
    static let reviewFailureLimit = 3

    func enqueueReview(_ run: ChatRunRecord, account: String, launch: ReviewSnapshot) throws -> Bool {
        guard self.preferences.withDefaults({ AgentLearningSettings.reviewEnabled(account, defaults: $0) }),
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
        let memory = self.preferences.withDefaults { defaults in
            AgentLearningSettings.memoryReviewEnabled(account, defaults: defaults)
                && thread.memoryTurns >= AgentLearningSettings.memoryInterval(account, defaults: defaults)
        }
        let skills = self.preferences.withDefaults { defaults in
            AgentLearningSettings.skillReviewEnabled(account, defaults: defaults)
                && thread.skillIterations >= AgentLearningSettings.skillInterval(account, defaults: defaults)
        }
        guard memory || skills else { return false }
        let kinds: [AgentLearningSettings.ReviewKind] = (memory ? [.memory] : []) + (skills ? [.skill] : [])
        return try dbQueue.write { db -> Bool in
            var skipped = false
            for kind in kinds {
                // One review of a kind at a time: its position moves only when it completes, so a second would reread the range.
                guard try !Self.hasOpenReview(threadID: run.threadID, kind: kind.rawValue, db: db) else { continue }
                skipped = try Self.skipRepeatedlyFailedRange(threadID: run.threadID, kind: kind, db: db) || skipped
                // Pi RPC has no supported clone/fork command that can annotate individual mixed-origin messages.
                // Use the planned GRDB fallback; the transcript retains sequence and immutable run provenance.
                guard let range = try Self.reviewConversation(
                    threadID: run.threadID, after: Self.reviewedSequence(run.threadID, kind, db), userOnly: kind == .memory, db: db
                )
                else { continue }
                let snapshot = ReviewSnapshot(
                    conversation: range.conversation,
                    arguments: launch.arguments,
                    environment: launch.environment,
                    memoryPrompt: launch.memoryPrompt
                )
                let effort = self.preferences.withDefaults { AgentLearningSettings.reviewEffort(account, kind: kind, defaults: $0) }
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
            }
            return skipped
        }
    }

    /// The items after `position`, oldest first, up to the character limit; nil when there are none. With `userOnly`, as
    /// for memory, the items of runs the user did not start (a task's, a notice's) are passed over: what every chat is
    /// given never comes from them.
    static func reviewConversation(
        threadID: String,
        after position: Int64,
        through: Int64? = nil,
        limit: Int = reviewSnapshotCharacterLimit,
        userOnly: Bool = false,
        db: Database
    ) throws -> (conversation: String, throughSeq: Int64, isComplete: Bool)? {
        let rows = try Row.fetchCursor(db, sql: """
        SELECT i.seq,i.data,r.origin FROM chat_items i LEFT JOIN chat_runs r ON r.id=i.runID
        WHERE i.threadID=? AND i.seq>? AND (? IS NULL OR i.seq<=?) ORDER BY i.seq
        """, arguments: [threadID, position, through, through])
        var items: [String] = []
        var used = 0
        var throughSeq: Int64?
        var isComplete = true
        while let row = try rows.next() {
            let origin: String? = row["origin"]
            let seq: Int64 = row["seq"]
            if userOnly, origin != "user" {
                throughSeq = seq
                continue
            }
            var data: String = row["data"]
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
        let memory = kind != "skill" && preferences.withDefaults { AgentLearningSettings.memoryReviewEnabled(account, defaults: $0) }
        let skills = kind != "memory" && preferences.withDefaults { AgentLearningSettings.skillReviewEnabled(account, defaults: $0) }
        return memory && skills ? "combined" : memory ? "memory" : skills ? "skill" : nil
    }

}
