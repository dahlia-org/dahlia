import DahliaStorage
import DahliaUI
@testable import DahliaAI
@testable import DahliaDomain
#if canImport(Testing)
    import DahliaFoundation
    import Foundation
    import GRDB
    import Testing

    /// Each kind of review reads what its last completed review did not, so nothing is reread or skipped silently.
    struct PiLearningReviewRangeTests {
        private struct Fixture {
            let store: ChatThreadStore
            let chat: ChatSessionEngine
            let account = "review-range-\(UUID())"
            let thread = UUID.v7().uuidString
            let run: ChatRunRecord

            init() throws {
                store = try ChatThreadStore(dbQueue: AppDatabaseManager(path: ":memory:").dbQueue)
                chat = ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service, historyStore: store)
                try store.createThread(ChatThreadRecord(id: thread, accountID: account, title: "test", createdAt: .now, updatedAt: .now))
                let id = UUID.v7()
                run = try store.enqueueRun(ChatRunRecord(
                    id: id, threadID: thread, rootRunID: id, status: "completed", input: "", effort: "medium", approvalMethod: "ask", createdAt: .now
                ))
            }

            func say(_ texts: String...) throws {
                try store.appendItems(
                    threadID: thread,
                    items: texts.map { .object(["type": .string("message"), "role": .string("user"), "content": .string($0)]) },
                    runID: run.id
                )
            }

            /// Makes the next user run due for the given kinds, then queues it.
            func enqueue(memory: Bool = false, skill: Bool = true) async throws {
                try await store.dbQueue.write { db in
                    try db.execute(
                        sql: "UPDATE chat_threads SET memoryTurns=?, skillIterations=? WHERE id=?",
                        arguments: [memory ? 10 : 0, skill ? 10 : 0, thread]
                    )
                }
                try await chat.enqueueReview(run, account: account)
            }

            func open(_ kind: String) async throws -> AgentReviewRecord? {
                try await store.dbQueue.read {
                    try AgentReviewRecord.fetchOne(
                        $0, sql: "SELECT * FROM agent_reviews WHERE kind=? AND status IN ('pending','running')", arguments: [kind]
                    )
                }
            }

            func position(_ kind: AgentLearningSettings.ReviewKind) async throws -> Int64? {
                try await store.dbQueue.read {
                    try Int64.fetchOne($0, sql: "SELECT \(kind.positionColumn) FROM chat_threads WHERE id=?", arguments: [thread])
                }
            }

            func counter(_ kind: AgentLearningSettings.ReviewKind) async throws -> Int? {
                try await store.dbQueue.read {
                    try Int.fetchOne($0, sql: "SELECT \(kind.counterColumn) FROM chat_threads WHERE id=?", arguments: [thread])
                }
            }
        }

        @Test func modelReadsExcludeLegacyMemoryFromActivityAndSkillReviews() async throws {
            let fixture = try Fixture()
            try fixture.say("keep this")
            try fixture.store.appendItems(threadID: fixture.thread, items: ["tool_call", "tool_result"].map {
                .object(["type": .string($0), "name": .string("memory"), "arguments": .string("private"), "result": .string("private")])
            }, runID: fixture.run.id)
            let activity = try fixture.store.readForTool(threadID: fixture.thread, arguments: ["view": .string("activity")])
            #expect(activity.objectValue?["items"]?.arrayValue?.count == 1)
            let direct = try fixture.store.readForTool(threadID: fixture.thread, arguments: [
                "view": .string("activity"), "item_cursor": .string("2"), "text_offset": .number(1),
            ])
            #expect(direct.objectValue?["items"]?.arrayValue?.isEmpty == true)
            try await fixture.enqueue()
            let job = try #require(try await fixture.open("skill"))
            #expect(!job.snapshot.contains("private") && job.throughSeq == 2)
            try fixture.say("later")
            try await fixture.store.dbQueue.write { db in
                try db.execute(sql: """
                UPDATE agent_reviews SET snapshot=json_set(snapshot,'$.conversation','private','$.memoryPrompt','private') WHERE id=?
                """, arguments: [job.id])
            }
            let claimed = try #require(try await fixture.chat.learning.claimReview(job, kind: "skill"))
            #expect(claimed.snapshot.contains("keep this"))
            #expect(!claimed.snapshot.contains("private") && !claimed.snapshot.contains("later"))
            #expect(claimed.throughSeq == 2)
        }

        @Test func privateFileResultsStayInOwnerHistoryButOutOfModelReads() async throws {
            let fixture = try Fixture()
            try fixture.say("keep this")
            for tool in ["read", "edit", "write", "ls"] {
                let call = try ChatHistoryCodec.assistantItems(["content": .array([.object([
                    "type": .string("toolCall"), "name": .string(tool), "arguments": .string("private input"),
                ])])]).last!
                let result = try ChatHistoryCodec.toolResult([
                    "toolName": .string(tool), "content": .string("private output"), "isError": .bool(tool == "edit"),
                    "details": .object(["dahliaPrivateMemory": .bool(true)]),
                ])
                try fixture.store.appendItems(threadID: fixture.thread, items: [call, result], runID: fixture.run.id)
            }
            let activity = try fixture.store.readForTool(threadID: fixture.thread, arguments: ["view": .string("activity")])
            #expect(!String(describing: activity).contains("private"))
            for seq in [2, 4, 6, 8] {
                let direct = try fixture.store.readForTool(threadID: fixture.thread, arguments: [
                    "view": .string("activity"), "item_cursor": .string(String(seq)), "text_offset": .number(1),
                ])
                #expect(direct.objectValue?["items"]?.arrayValue?.isEmpty == true)
            }
            try await fixture.enqueue()
            let job = try #require(try await fixture.open("skill"))
            #expect(job.snapshot.contains("keep this") && !job.snapshot.contains("private"))
            #expect(try await fixture.store.dbQueue.read {
                try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM chat_items WHERE threadID=? AND data LIKE '%private output%'", arguments: [fixture.thread])
            } == 4)
        }

        @Test func onlySkillReviewsAreQueued() async throws {
            let fixture = try Fixture()
            try fixture.say("first", "second")
            try await fixture.enqueue(memory: true, skill: false)
            #expect(try await fixture.open("memory") == nil)
            #expect(try await fixture.open("skill") == nil)
            try await fixture.enqueue(memory: true, skill: true)
            #expect(try await fixture.open("memory") == nil)
            let skill = try #require(try await fixture.open("skill"))
            #expect(skill.snapshot.contains("first") && skill.snapshot.contains("second") && skill.throughSeq == 1)
        }

        @Test(arguments: ["interrupted", "cancelled", "failed"])
        func unfinishedReviewLeavesItsRangeForTheNext(status: String) async throws {
            let fixture = try Fixture()
            try fixture.say("first")
            try await fixture.enqueue()
            let review = try #require(try await fixture.open("skill"))
            try await fixture.chat.learning.finishReview(review, status: status)
            #expect(try await fixture.position(.skill) == -1)

            try fixture.say("second")
            try await fixture.enqueue()
            let next = try #require(try await fixture.open("skill"))
            #expect(next.id != review.id && next.snapshot.contains("first") && next.snapshot.contains("second"))
        }

        @Test(arguments: ["pending", "running"])
        func openReviewOfTheSameKindDefersTheNext(status: String) async throws {
            let fixture = try Fixture()
            try fixture.say("first")
            try await fixture.enqueue()
            let review = try #require(try await fixture.open("skill"))
            try await fixture.store.dbQueue
                .write { try $0.execute(sql: "UPDATE agent_reviews SET status=? WHERE id=?", arguments: [status, review.id]) }
            try fixture.say("second")
            try await fixture.enqueue()
            #expect(try await fixture.store.dbQueue.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM agent_reviews") } == 1)
            // The count stays due, so the run after this review finishes queues the rest.
            #expect(try await fixture.counter(.skill) == 10)
        }

        @Test func modelErrorFailsAndAbortInterrupts() {
            #expect(AgentLearningEngine.reviewOutcome(lastStopReason: "error") == "failed")
            #expect(AgentLearningEngine.reviewOutcome(lastStopReason: nil) == "failed")
            #expect(AgentLearningEngine.reviewOutcome(lastStopReason: "aborted") == "interrupted")
            for reason in ["stop", "toolUse", "length"] {
                #expect(AgentLearningEngine.reviewOutcome(lastStopReason: reason) == "completed")
            }
        }

        @Test func rangeThatKeepsFailingIsSkippedAfterTheLimit() async throws {
            let fixture = try Fixture()
            try fixture.say("poison")
            for attempt in 1 ... AgentLearningStore.reviewFailureLimit {
                try await fixture.enqueue()
                let review = try #require(try await fixture.open("skill"), "attempt \(attempt)")
                #expect(review.snapshot.contains("poison"))
                try await fixture.chat.learning.finishReview(review, status: "failed")
            }
            try fixture.say("later-item")
            try await fixture.enqueue()
            let next = try #require(try await fixture.open("skill"))
            #expect(!next.snapshot.contains("poison") && next.snapshot.contains("later-item"))
            #expect(try await fixture.position(.skill) == 0)
        }

        @Test(arguments: [AgentLearningSettings.ReviewKind.skill])
        func growingFailedRangesSkipOnlyItemsWithThreeAttempts(kind: AgentLearningSettings.ReviewKind) async throws {
            let fixture = try Fixture()
            for attempt in 0 ..< AgentLearningStore.reviewFailureLimit {
                try fixture.say("attempt-\(attempt)")
                try await fixture.enqueue(memory: kind == .memory, skill: kind == .skill)
                let review = try #require(try await fixture.open(kind.rawValue))
                #expect(review.throughSeq == Int64(attempt))
                try await fixture.chat.learning.finishReview(review, status: "failed")
            }
            try fixture.say("new-item")
            try await fixture.enqueue(memory: kind == .memory, skill: kind == .skill)
            let next = try #require(try await fixture.open(kind.rawValue))
            #expect(try await fixture.position(kind) == 0)
            #expect(!next.snapshot.contains("attempt-0"))
            #expect(next.snapshot.contains("attempt-1") && next.snapshot.contains("attempt-2") && next.snapshot.contains("new-item"))

            try await fixture.chat.learning.finishReview(next, status: "failed")
            try await fixture.enqueue(memory: kind == .memory, skill: kind == .skill)
            let later = try #require(try await fixture.open(kind.rawValue))
            #expect(try await fixture.position(kind) == 1)
            #expect(!later.snapshot.contains("attempt-1") && later.snapshot.contains("attempt-2") && later.snapshot.contains("new-item"))
        }

        @Test func limitCutsTheRangeAndKeepsTheCountDue() async throws {
            let fixture = try Fixture()
            let half = String(repeating: "a", count: AgentLearningStore.reviewSnapshotCharacterLimit * 6 / 10)
            try fixture.say(half + "ITEM_ONE", half + "ITEM_TWO")
            try await fixture.enqueue()
            let review = try #require(try await fixture.open("skill"))
            #expect(review.snapshot.contains("ITEM_ONE") && !review.snapshot.contains("ITEM_TWO") && review.throughSeq == 0)
            #expect(try await fixture.counter(.skill) == 10)
            try await fixture.chat.learning.finishReview(review, status: "completed")
            try await fixture.chat.enqueueReview(fixture.run, account: fixture.account)
            let rest = try #require(try await fixture.open("skill"))
            #expect(rest.snapshot.contains("ITEM_TWO") && rest.throughSeq == 1)
            #expect(try await fixture.counter(.skill) == 0)
        }

        @Test func itemLongerThanTheLimitIsCut() throws {
            let store = try ChatThreadStore(dbQueue: AppDatabaseManager(path: ":memory:").dbQueue)
            let thread = UUID.v7().uuidString
            try store.createThread(
                ChatThreadRecord(id: thread, accountID: "local", title: "test", createdAt: .now, updatedAt: .now),
                items: [.object(["type": .string("message"), "role": .string("user"), "content": .string(String(repeating: "x", count: 50))])]
            )
            let range = try store.dbQueue.read { try AgentLearningStore.reviewConversation(threadID: thread, after: -1, limit: 20, db: $0) }
            #expect(range?.throughSeq == 0 && range?.isComplete == true)
            #expect(try store.dbQueue.read { try AgentLearningStore.reviewConversation(threadID: thread, after: 0, db: $0) } == nil)
        }
    }
#endif
