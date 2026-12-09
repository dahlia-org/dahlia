import DahliaStorage
@testable import DahliaAI
@testable import DahliaDomain
#if canImport(Testing)
    import DahliaFoundation
    import Foundation
    import GRDB
    import Testing
    @testable import Dahlia
    @testable import DahliaUI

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
                chat = ChatSessionEngine(runtime: PiRuntimeService(), historyStore: store)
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
            func enqueue(memory: Bool = true, skill: Bool = false) async throws {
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

        @Test func memoryAndSkillKeepTheirOwnPositions() async throws {
            let fixture = try Fixture()
            try fixture.say("first", "second")
            try await fixture.enqueue(memory: true)
            let memory = try #require(try await fixture.open("memory"))
            #expect(try await fixture.open("skill") == nil)
            #expect(memory.snapshot.contains("first") && memory.snapshot.contains("second") && memory.throughSeq == 1)
            try await fixture.chat.learning.finishReview(memory, status: "completed")
            #expect(try await fixture.position(.memory) == 1)
            #expect(try await fixture.position(.skill) == -1)

            try fixture.say("third")
            try await fixture.enqueue(memory: true, skill: true)
            let nextMemory = try #require(try await fixture.open("memory"))
            let skill = try #require(try await fixture.open("skill"))
            #expect(!nextMemory.snapshot.contains("first") && nextMemory.snapshot.contains("third"))
            // The skill review has not read anything yet, so it starts from the beginning.
            #expect(skill.snapshot.contains("first") && skill.snapshot.contains("third") && skill.throughSeq == 2)
        }

        @Test(arguments: ["interrupted", "cancelled", "failed"])
        func unfinishedReviewLeavesItsRangeForTheNext(status: String) async throws {
            let fixture = try Fixture()
            try fixture.say("first")
            try await fixture.enqueue()
            let review = try #require(try await fixture.open("memory"))
            try await fixture.chat.learning.finishReview(review, status: status)
            #expect(try await fixture.position(.memory) == -1)

            try fixture.say("second")
            try await fixture.enqueue()
            let next = try #require(try await fixture.open("memory"))
            #expect(next.id != review.id && next.snapshot.contains("first") && next.snapshot.contains("second"))
        }

        @Test(arguments: ["pending", "running"])
        func openReviewOfTheSameKindDefersTheNext(status: String) async throws {
            let fixture = try Fixture()
            try fixture.say("first")
            try await fixture.enqueue()
            let review = try #require(try await fixture.open("memory"))
            try await fixture.store.dbQueue
                .write { try $0.execute(sql: "UPDATE agent_reviews SET status=? WHERE id=?", arguments: [status, review.id]) }
            try fixture.say("second")
            try await fixture.enqueue()
            #expect(try await fixture.store.dbQueue.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM agent_reviews") } == 1)
            // The count stays due, so the run after this review finishes queues the rest.
            #expect(try await fixture.counter(.memory) == 10)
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
                let review = try #require(try await fixture.open("memory"), "attempt \(attempt)")
                #expect(review.snapshot.contains("poison"))
                try await fixture.chat.learning.finishReview(review, status: "failed")
            }
            try fixture.say("later-item")
            try await fixture.enqueue()
            let next = try #require(try await fixture.open("memory"))
            #expect(!next.snapshot.contains("poison") && next.snapshot.contains("later-item"))
            #expect(try await fixture.position(.memory) == 0)
        }

        @Test(arguments: AgentLearningSettings.ReviewKind.allCases)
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
            let review = try #require(try await fixture.open("memory"))
            #expect(review.snapshot.contains("ITEM_ONE") && !review.snapshot.contains("ITEM_TWO") && review.throughSeq == 0)
            #expect(try await fixture.counter(.memory) == 10)
            try await fixture.chat.learning.finishReview(review, status: "completed")
            try await fixture.chat.enqueueReview(fixture.run, account: fixture.account)
            let rest = try #require(try await fixture.open("memory"))
            #expect(rest.snapshot.contains("ITEM_TWO") && rest.throughSeq == 1)
            #expect(try await fixture.counter(.memory) == 0)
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
