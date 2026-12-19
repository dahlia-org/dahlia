import DahliaStorage
import DahliaUI
@testable import DahliaDomain
#if canImport(Testing)
    import DahliaFoundation
    import Foundation
    import GRDB
    import SQLite3
    import Testing
    @testable import DahliaAI

    /// Reads that run on every turn or review must cost the same in a thread ten times longer.
    /// `EXPLAIN QUERY PLAN` cannot show this: `SEARCH … (threadID=?)` still walks every item of that thread.
    struct ChatHistoryReadBoundTests {
        /// SQLite virtual machine instructions `body` runs on the queue's one connection, counted in steps of `granularity`.
        private static func instructions(_ queue: any WriteDatabase, _ body: () async throws -> Void) async throws -> Int {
            let counter = UnsafeMutablePointer<Int>.allocate(capacity: 1)
            counter.initialize(to: 0)
            defer { counter.deallocate() }
            let address = Int(bitPattern: counter)
            try await queue.writer.writeWithoutTransaction { db in
                sqlite3_progress_handler(db.sqliteConnection, 10, { context in
                    context?.assumingMemoryBound(to: Int.self).pointee += 1
                    return 0
                }, UnsafeMutableRawPointer(bitPattern: address))
            }
            var failure: (any Error)?
            do { try await body() } catch { failure = error }
            try await queue.writer.writeWithoutTransaction { sqlite3_progress_handler($0.sqliteConnection, 0, nil, nil) }
            if let failure { throw failure }
            return counter.pointee * 10
        }

        /// A thread of `messages` alternating user and assistant messages, then `trailing` notifications and tool results.
        @discardableResult
        private static func insertThread(
            _ queue: any WriteDatabase, id: String, account: String, messages: Int, trailing: Int = 0, runStatus: String = "completed"
        ) async throws -> UUID {
            let run = UUID.v7()
            try await queue.write { db in
                try db.execute(sql: """
                INSERT INTO chat_threads(id, accountID, title, createdAt, updatedAt) VALUES(?, ?, 'History', ?, ?);
                INSERT INTO chat_runs(id, threadID, rootRunID, status, input, effort, approvalMethod, createdAt)
                VALUES(?, ?, ?, ?, ?, 'low', 'ask', ?);
                """, arguments: [
                    id, account, Date.now, Date.now, run, id, run, runStatus,
                    ChatHistoryCodec.encodeInputs([.text("resume")]), Date.now,
                ])
                try db.execute(sql: """
                WITH RECURSIVE n(i) AS (VALUES(0) UNION ALL SELECT i+1 FROM n WHERE i < ? - 1)
                INSERT INTO chat_items(id, threadID, seq, data, createdAt, runID)
                SELECT randomblob(16), ?, i,
                    CASE WHEN i < ? THEN json_object(
                        'type', 'message', 'role', CASE i % 2 WHEN 0 THEN 'user' ELSE 'assistant' END,
                        'content', 'message ' || i || ' ' || hex(randomblob(60)))
                    WHEN i % 2 = 0 THEN json_object('type', 'thread_notification', 'content', 'note')
                    ELSE json_object('type', 'tool_result', 'name', 'bash', 'result', 'output') END,
                    strftime('%Y-%m-%d %H:%M:%f', '2026-01-01', '+' || i || ' seconds'), ?
                FROM n
                """, arguments: [messages + trailing, id, messages, run])
            }
            return run
        }

        private static func expectFlat(_ short: Int, _ long: Int, _ name: String) {
            #expect(long < short * 2, Comment(rawValue: "\(name): \(short) → \(long) instructions"))
            print("\(name): \(short) → \(long) VM instructions")
        }

        @Test func optimizerReadsTheSameAmountFromLongThreadsAndTrailingNotifications() async throws {
            var counts: [Int] = []
            for (messages, trailing) in [(2400, 0), (24000, 0), (2400, 24000)] {
                let database = try AppDatabaseManager(path: ":memory:")
                let account = "optimizer-\(UUID())"
                try await Self.insertThread(database.dbQueue, id: UUID.v7().uuidString, account: account, messages: messages, trailing: trailing)
                let chat = ChatSessionEngine(
                    runtime: TestPiRuntime { _ in TestPiTransport() }.service,
                    historyStore: ChatThreadStore(dbQueue: database.dbQueue)
                )
                var pairs: [JSONValue] = []
                try await counts.append(Self.instructions(database.dbQueue) {
                    pairs = try await chat.learning.recentRequests(account: account, excluding: "other")
                })
                #expect(pairs.count == AgentLearningStore.optimizerMessageLimit)
                let newest = pairs.first?.objectValue
                #expect(newest?["task_input"]?.stringValue?.hasPrefix("message \(messages - 2) ") == true)
                #expect(newest?["assistant_response"]?.stringValue?.hasPrefix("message \(messages - 1) ") == true)
            }
            Self.expectFlat(counts[0], counts[1], "recentRequests, 10x messages")
            Self.expectFlat(counts[0], counts[2], "recentRequests, 10x trailing notifications")
        }

        @Test func optimizerMaterializesOnlyTheGlobalMessageWindow() async throws {
            let database = try AppDatabaseManager(path: ":memory:")
            let account = "optimizer-payload-\(UUID())"
            let limit = AgentLearningStore.optimizerMessageLimit * 4
            for _ in 0 ..< 3 {
                let thread = UUID.v7().uuidString
                try await Self.insertThread(database.dbQueue, id: thread, account: account, messages: limit)
                try await database.dbQueue.write { db in
                    try db.execute(sql: """
                    UPDATE chat_items SET data=json_set(data, '$.content', json_extract(data, '$.content') || ?) WHERE threadID=?
                    """, arguments: [String(repeating: "x", count: 4096), thread])
                }
            }
            let counter = UnsafeMutablePointer<Int>.allocate(capacity: 1)
            counter.initialize(to: 0)
            defer { counter.deallocate() }
            let address = Int(bitPattern: counter)
            try await database.dbQueue.writer.writeWithoutTransaction { db in
                sqlite3_trace_v2(db.sqliteConnection, UInt32(SQLITE_TRACE_ROW), { _, context, statement, _ in
                    if let context, let statement, let sql = sqlite3_sql(OpaquePointer(statement)),
                       String(cString: sql).contains(" AS content") {
                        context.assumingMemoryBound(to: Int.self).pointee += 1
                    }
                    return 0
                }, UnsafeMutableRawPointer(bitPattern: address))
            }
            let chat = ChatSessionEngine(
                runtime: TestPiRuntime { _ in TestPiTransport() }.service,
                historyStore: ChatThreadStore(dbQueue: database.dbQueue)
            )
            var pairs: [JSONValue] = []
            var failure: (any Error)?
            do { pairs = try await chat.learning.recentRequests(account: account, excluding: "other") } catch { failure = error }
            try await database.dbQueue.writer.writeWithoutTransaction { sqlite3_trace_v2($0.sqliteConnection, 0, nil, nil) }
            if let failure { throw failure }
            #expect(counter.pointee == limit)
            #expect(pairs.count == AgentLearningStore.optimizerMessageLimit)
            #expect(pairs.first?.objectValue?["task_input"]?.stringValue?.hasPrefix("message \(limit - 2) ") == true)
            #expect(pairs.first?.objectValue?["assistant_response"]?.stringValue?.hasPrefix("message \(limit - 1) ") == true)
        }

        @Test func freshSessionBoundaryIgnoresThreadLength() async throws {
            var counts: [Int] = []
            for messages in [2000, 20000] {
                let database = try AppDatabaseManager(path: ":memory:")
                let thread = UUID.v7().uuidString
                try await Self.insertThread(database.dbQueue, id: thread, account: "local", messages: messages)
                let store = ChatThreadStore(dbQueue: database.dbQueue)
                var boundary: Int64?
                var replied = false
                try await counts.append(Self.instructions(database.dbQueue) {
                    boundary = try store.freshSessionSequence(threadID: thread)
                    replied = try store.hasAssistantReply(threadID: thread)
                })
                #expect(boundary == -1 && replied)
            }
            Self.expectFlat(counts[0], counts[1], "fresh session boundary")
        }

        @Test func reviewSnapshotReadsUpToItsLimit() async throws {
            var counts: [Int] = []
            for messages in [2000, 20000] {
                let database = try AppDatabaseManager(path: ":memory:")
                let account = "review-bound-\(UUID())"
                let thread = UUID.v7().uuidString
                let run = try await Self.insertThread(database.dbQueue, id: thread, account: account, messages: messages)
                try await database.dbQueue.write { try $0.execute(sql: "UPDATE chat_threads SET skillIterations=10 WHERE id=?", arguments: [thread]) }
                let store = ChatThreadStore(dbQueue: database.dbQueue)
                let chat = ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service, historyStore: store)
                let record = try #require(try store.run(id: run))
                try await counts.append(Self.instructions(database.dbQueue) { try await chat.enqueueReview(record, account: account) })
                let review = try #require(try await database.dbQueue.read { try AgentReviewRecord.fetchOne($0) })
                #expect(review.snapshot.count < AgentLearningStore.reviewSnapshotCharacterLimit * 2)
            }
            Self.expectFlat(counts[0], counts[1], "review snapshot")
        }

        @Test func reviewEnqueueIgnoresConsumedFailedHistory() async throws {
            var counts: [Int] = []
            for failures in [2000, 20000] {
                let database = try AppDatabaseManager(path: ":memory:")
                let account = "review-failures-\(UUID())"
                let thread = UUID.v7().uuidString
                let run = try await Self.insertThread(database.dbQueue, id: thread, account: account, messages: 4)
                try await database.dbQueue.write { db in
                    try db.execute(sql: "UPDATE chat_threads SET skillReviewedSeq=1, skillIterations=10 WHERE id=?", arguments: [thread])
                    try db.execute(sql: """
                    WITH RECURSIVE n(i) AS (VALUES(0) UNION ALL SELECT i+1 FROM n WHERE i < ? - 1)
                    INSERT INTO agent_reviews(id, accountID, threadID, kind, snapshot, effort, status, createdAt, throughSeq)
                    SELECT hex(randomblob(16)), ?, ?, 'skill', '', 'medium', 'failed', ?, i % 2 FROM n
                    """, arguments: [failures, account, thread, Date.now])
                }
                let store = ChatThreadStore(dbQueue: database.dbQueue)
                let chat = ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service, historyStore: store)
                let record = try #require(try store.run(id: run))
                try await counts.append(Self.instructions(database.dbQueue) { try await chat.enqueueReview(record, account: account) })
                let review = try #require(try await database.dbQueue.read {
                    try AgentReviewRecord.fetchOne($0, sql: "SELECT * FROM agent_reviews WHERE threadID=? AND status='pending'", arguments: [thread])
                })
                #expect(review.throughSeq == 3)
                #expect(review.snapshot.contains("message 2 ") && !review.snapshot.contains("message 0 "))
            }
            Self.expectFlat(counts[0], counts[1], "review enqueue, 10x consumed failures")
        }

        @Test func restartRecoveryIgnoresOtherThreadsHistory() async throws {
            var counts: [Int] = []
            for messages in [2000, 20000] {
                let database = try AppDatabaseManager(path: ":memory:")
                try await Self.insertThread(database.dbQueue, id: UUID.v7().uuidString, account: "local", messages: messages)
                try await Self.insertThread(database.dbQueue, id: UUID.v7().uuidString, account: "local", messages: 1, runStatus: "running")
                let store = ChatThreadStore(dbQueue: database.dbQueue)
                try await counts.append(Self.instructions(database.dbQueue) { try store.recoverInterruptedThreads(continuing: true) })
                #expect(try await database.dbQueue.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM chat_runs WHERE origin='restart'") } == 1)
            }
            Self.expectFlat(counts[0], counts[1], "restart recovery")
        }
    }
#endif
