import DahliaStorage
@testable import DahliaAI
@testable import DahliaDomain
#if canImport(Testing)
    import DahliaFoundation
    import Foundation
    import GRDB
    import os
    import Testing
    @testable import DahliaUI

    struct PiLearningRuntimeTests {
        private func store() throws -> ChatThreadStore {
            let db = try AppDatabaseManager(path: ":memory:").dbQueue
            return ChatThreadStore(dbQueue: db)
        }

        @Test func dreamingGroupsDialogueByTurnCompletionAcrossCutoff() async throws {
            let store = try store()
            let thread = UUID.v7().uuidString
            let cutoff = Date(timeIntervalSince1970: 1_800_000_000)
            let start = cutoff.addingTimeInterval(-60)
            let end = cutoff.addingTimeInterval(60)
            try store.createThread(ChatThreadRecord(id: thread, accountID: "synthetic", title: "test", createdAt: start, updatedAt: start))
            let id = UUID.v7()
            _ = try store.enqueueRun(ChatRunRecord(
                id: id, threadID: thread, rootRunID: id, status: "completed", input: "", effort: "medium",
                approvalMethod: "ask", createdAt: start, completedAt: end
            ))
            try store.appendItems(threadID: thread, items: [
                .object(["type": .string("message"), "role": .string("user"), "content": .string("Is it done?")]),
                .object(["type": .string("message"), "role": .string("assistant"), "content": .string("Confirmed")]),
            ], runID: id)
            try await store.dbQueue.write { db in
                try db.execute(
                    sql: "UPDATE chat_items SET createdAt = CASE WHEN seq = 0 THEN ? ELSE ? END WHERE threadID = ?",
                    arguments: [start, end, thread]
                )
            }
            #expect(try store.agents.dreamHistory(threadID: thread, since: .distantPast, before: cutoff).isEmpty)
            let next = try store.agents.dreamHistory(threadID: thread, since: cutoff, before: .distantFuture)
            #expect(next.contains("Is it done?") && next.contains("Confirmed"))
        }

        @Test func dreamingKeepsUserRunProvenanceWithoutQueueingSharedMemory() async throws {
            let store = try store()
            let thread = UUID.v7().uuidString
            var record = ChatThreadRecord(id: thread, accountID: "synthetic", title: "test", createdAt: .now, updatedAt: .now)
            record.memoryTurns = 10
            try store.createThread(
                record,
                items: [.object(["type": .string("message"), "role": .string("user"), "content": .string("unknown origin")])]
            )
            let userID = UUID.v7()
            let user = try store.enqueueRun(ChatRunRecord(
                id: userID,
                threadID: thread,
                rootRunID: userID,
                status: "completed",
                input: "",
                effort: "medium",
                approvalMethod: "ask",
                createdAt: .now
            ))
            try store.appendItems(
                threadID: thread,
                items: [.object(["type": .string("message"), "role": .string("user"), "content": .string("human statement")])],
                runID: user.id
            )
            let machine = try store.enqueueRun(ChatRunRecord(
                id: .v7(),
                threadID: thread,
                rootRunID: userID,
                status: "completed",
                input: "",
                effort: "medium",
                approvalMethod: "ask",
                createdAt: .now
            ))
            try store.appendItems(
                threadID: thread,
                items: [.object(["type": .string("message"), "role": .string("user"), "content": .string("machine statement")])],
                runID: machine.id
            )
            let chat = ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service, historyStore: store)
            try await chat.enqueueReview(user, account: "synthetic")
            #expect(try await store.dbQueue.read { try AgentReviewRecord.fetchAll($0).isEmpty })
            let dialogue = try store.agents.dreamHistory(threadID: thread, since: .distantPast, before: .distantFuture)
            #expect(dialogue.contains("human statement"))
            #expect(!dialogue.contains("machine statement") && !dialogue.contains("unknown origin"))
        }

        @Test(arguments: ["memory", "skill", "combined"], ["completed", "failed", "interrupted"])
        func reviewOutcomePreservesKind(kind: String, status: String) async throws {
            let store = try store()
            let thread = UUID.v7().uuidString
            try store.createThread(ChatThreadRecord(id: thread, accountID: "synthetic", title: "test", createdAt: .now, updatedAt: .now))
            let job = AgentReviewRecord(
                id: UUID.v7().uuidString, accountID: "synthetic", threadID: thread, kind: kind,
                snapshot: "saved", model: nil, effort: "medium", status: "running", createdAt: .now
            )
            try await store.dbQueue.write { try job.insert($0) }
            let chat = ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service, historyStore: store)
            try await chat.learning.finishReview(job, status: status)
            let run = try await store.dbQueue.read { db in
                try #require(try AgentSystemRunRecord.fetchOne(db))
            }
            #expect(run.task == (kind == "memory" ? "memoryReview" : kind == "skill" ? "skillReview" : "review"))
            #expect(run.status == status)
        }

        @Test func memoryAndSkillReviewsKeepIndependentModelsAndEffort() throws {
            let account = "review-model-\(UUID())"
            let suite = "ReviewModels.\(UUID())"
            let defaults = try #require(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let legacyModel = "agentReviewModel.\(account)"
            let legacyEffort = "agentReviewEffort.\(account)"
            let model = { (reference: String) in
                AIModel(
                    id: reference,
                    model: reference,
                    displayName: reference,
                    description: "",
                    hidden: false,
                    isDefault: false,
                    supportedReasoningEfforts: [],
                    defaultReasoningEffort: "medium",
                    inputModalities: nil
                )
            }
            let models = [model("openai/gpt-6.1-sol"), model("openai/gpt-6-luna")]
            #expect(AgentLearningRuntimePolicy.prepareReviewModel(
                account,
                kind: .memory,
                models: models,
                defaults: PreferencesAccess(defaults: defaults)
            ) == "openai/gpt-6-luna")
            #expect(AgentLearningSettings.reviewEffort(account, kind: .memory, defaults: PreferencesAccess(defaults: defaults)) == "medium")
            // A changed catalog/chat default does not replace the saved review selection.
            #expect(AgentLearningRuntimePolicy
                .prepareReviewModel(account, kind: .memory, models: [models[0]], defaults: PreferencesAccess(defaults: defaults)) ==
                "openai/gpt-6-luna")
            defaults.set("anthropic/claude-haiku-5-5", forKey: legacyModel)
            defaults.set("low", forKey: legacyEffort)
            #expect(AgentLearningSettings
                .reviewModel(account, kind: .skill, defaults: PreferencesAccess(defaults: defaults)) == "anthropic/claude-haiku-5-5")
            defaults.set("high", forKey: AgentLearningSettings.reviewEffortKey(account, kind: .memory))
            #expect(AgentLearningSettings.reviewEffort(account, kind: .skill, defaults: PreferencesAccess(defaults: defaults)) == "low")
            #expect(AgentLearningSettings.reviewEffort(account, kind: .memory, defaults: PreferencesAccess(defaults: defaults)) == "high")
            #expect(AgentLearningSettings.reviewModel(account, kind: .memory, defaults: PreferencesAccess(defaults: defaults)) == "openai/gpt-6-luna")
        }

        @Test func onlySkillReviewsQueueAndLegacySnapshotsArePreserved() async throws {
            let store = try store()
            let account = "review-queue-\(UUID())"
            let thread = UUID.v7().uuidString
            var record = ChatThreadRecord(id: thread, accountID: account, title: "test", createdAt: .now, updatedAt: .now)
            record.memoryTurns = 10
            record.skillIterations = 10
            try store.createThread(record)
            let id = UUID.v7()
            let run = try store.enqueueRun(ChatRunRecord(
                id: id,
                threadID: thread,
                rootRunID: id,
                status: "completed",
                input: "",
                model: "chat/changing-model",
                effort: "high",
                approvalMethod: "ask",
                createdAt: .now
            ))
            // A review needs something to read; a thread without items queues none.
            try store.appendItems(
                threadID: thread, items: [.object(["type": .string("message"), "role": .string("user"), "content": .string("hello")])], runID: run.id
            )
            let chat = ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service, historyStore: store)
            try await chat.enqueueReview(run, account: account)
            try await chat.enqueueReview(run, account: account)
            let jobs = try await store.dbQueue.read { try AgentReviewRecord.fetchAll($0) }
            #expect(Set(jobs.map(\.kind)) == ["skill"])
            #expect(jobs.count == 1)
            #expect(jobs.allSatisfy { $0.model == nil && $0.effort == "medium" })
            #expect(try store.thread(id: thread, accountID: account).memoryTurns == 10)
            #expect(try store.thread(id: thread, accountID: account).skillIterations == 0)
            let legacy = AgentReviewRecord(
                id: UUID.v7().uuidString,
                accountID: account,
                threadID: thread,
                kind: "combined",
                snapshot: "complete original snapshot",
                model: "chat/old-model",
                effort: "high",
                status: "pending",
                createdAt: .now
            )
            try await store.dbQueue.write { db in
                try db.execute(sql: "DELETE FROM agent_reviews")
                try legacy.insert(db)
            }
            try await chat.learning.splitCombinedReview(legacy)
            let split = try await store.dbQueue.read { try AgentReviewRecord.fetchAll($0) }
            #expect(split.count == 2)
            #expect(Set(split.map(\.kind)) == ["memory", "skill"])
            #expect(split.allSatisfy { $0.snapshot == legacy.snapshot && $0.model == nil && $0.effort == "medium" })
            #expect(try await store.dbQueue.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM jobs_background WHERE indexKind='review'") } == 2)
        }

        @Test(arguments: ["memory", "combined"])
        func legacyMemoryReviewIsCancelledWithoutDiscoveringModels(kind: String) async throws {
            let store = try store()
            let account = "empty-review-\(UUID())"
            let thread = UUID.v7().uuidString
            try store.createThread(ChatThreadRecord(id: thread, accountID: account, title: "test", createdAt: .now, updatedAt: .now))
            let snapshot = AgentLearningEngine.ReviewSnapshot(
                conversation: "legacy unknown origin",
                arguments: [],
                environment: [:]
            )
            let legacy = try AgentReviewRecord(
                id: UUID.v7().uuidString, accountID: account, threadID: thread, kind: kind,
                snapshot: AgentLearningText.json(snapshot), model: nil, effort: "medium", status: "pending", createdAt: .now
            )
            try await store.dbQueue.write { try legacy.insert($0) }
            let pi = TestPiRuntime { _ in TestPiTransport(reply: TestPiRuntime.modelsReply([])) }
            defer { try? FileManager.default.removeItem(at: pi.rootURL) }
            let chat = ChatSessionEngine(runtime: pi.service, historyStore: store)
            if kind == "combined" { try await chat.learning.splitCombinedReview(legacy) }
            let memory = try await store.dbQueue.read {
                try #require(try AgentReviewRecord.fetchOne($0, sql: "SELECT * FROM agent_reviews WHERE kind='memory'"))
            }
            await chat.learning.runReview(memory)
            let result = try await store.dbQueue.read { try AgentReviewRecord.fetchOne($0, key: memory.id) }
            #expect(result?.status == "cancelled")
            #expect(pi.launches.all.isEmpty)
        }

        @Test func reviewLaunchRechecksSkillSettingBeforeCreatingTheProcess() async throws {
            let suite = "ReviewLaunch.\(UUID())"
            let defaults = try #require(UserDefaults(suiteName: suite))
            let pi = TestPiRuntime(preferences: PreferencesAccess(defaults: defaults)) { _ in TestPiTransport() }
            let key = AgentLearningSettings.skillReviewKey(AppAccount.key)
            defaults.set(false, forKey: key)
            defer {
                defaults.removePersistentDomain(forName: suite)
                try? FileManager.default.removeItem(at: pi.rootURL)
            }
            await #expect(throws: (any Error).self) {
                try await pi.service.connect(
                    .init(mode: .chat, cwd: pi.rootURL, profile: .review)
                )
            }
            #expect(pi.launches.all.isEmpty)
            await pi.service.shutdown()
        }

        @Test func reviewAuthorizationRejectsStaleAndCrossAccountPublications() async throws {
            let suite = "ReviewAuthorization.\(UUID())"
            let defaults = try #require(UserDefaults(suiteName: suite))
            let pi = TestPiRuntime(preferences: PreferencesAccess(defaults: defaults)) { _ in TestPiTransport() }
            defer {
                defaults.removePersistentDomain(forName: suite)
                try? FileManager.default.removeItem(at: pi.rootURL)
            }
            let store = try store()
            let thread = UUID.v7().uuidString
            try store.createThread(ChatThreadRecord(id: thread, accountID: "local", title: "test", createdAt: .now, updatedAt: .now))
            let review = AgentReviewRecord(
                id: UUID.v7().uuidString,
                accountID: "local",
                threadID: thread,
                kind: "combined",
                snapshot: "",
                effort: "medium",
                status: "running",
                createdAt: .now
            )
            try await store.dbQueue.write { try review.insert($0) }
            let authorize = AgentLearningEngine.reviewAuthorization(review, runtime: pi.service)
            try await store.dbQueue.read { try authorize($0) }
            try await store.dbQueue.write { try $0.execute(sql: "UPDATE agent_reviews SET status='cancelled' WHERE id=?", arguments: [review.id]) }
            let memory = AgentMemoryService(dbQueue: store.dbQueue)
            let skills = AgentSkillService(dbQueue: store.dbQueue)
            let root = URL(filePath: PiSandbox.realPath(pi.rootURL)).appending(path: "managed-skills")
            let create: JSONValue = .object(["operations": .array([.object([
                "action": .string("create"),
                "name": .string("sample"),
                "content": .string("---\nname: sample\ndescription: A test skill.\n---\nFollow the workflow."),
            ])])])
            await #expect(throws: (any Error).self) {
                try await skills.execute(
                    "skill_manage",
                    payload: create,
                    account: "local",
                    root: root,
                    thread: thread,
                    review: review.id,
                    authorize: authorize
                )
            }
            #expect(!FileManager.default.fileExists(atPath: root.appending(path: "sample").path))
            #expect(try memory.changes(account: "local").isEmpty)
            try await store.dbQueue.write { try $0.execute(sql: "UPDATE agent_reviews SET status='running' WHERE id=?", arguments: [review.id]) }
            pi.contextStore.beginActivation()
            await #expect(throws: (any Error).self) { try await store.dbQueue.read { try authorize($0) } }
            pi.contextStore.apply()
            let cancelled = Task { () throws in
                withUnsafeCurrentTask { $0?.cancel() }
                try await store.dbQueue.read { try authorize($0) }
            }
            await #expect(throws: (any Error).self) { try await cancelled.value }
        }

    }
#endif
