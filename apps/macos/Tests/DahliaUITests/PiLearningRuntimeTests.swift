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

        @Test func completeSnapshotKeepsProvenanceAndNotifiesOnce() async throws {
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
            let job = try await store.dbQueue.read { db in
                try #require(try AgentReviewRecord.fetchOne(db, sql: "SELECT * FROM agent_reviews"))
            }
            // Memory reads only what the user's own runs hold; a task's or an unknown run's items never become memory.
            #expect(job.kind == "memory" && job.snapshot.contains("human statement"))
            #expect(!job.snapshot.contains("unknown origin") && !job.snapshot.contains("machine statement"))
            #expect(job.snapshot.contains("user-conversation") && !job.snapshot.contains("machine-or-unknown"))
            #expect(try store.thread(id: thread, accountID: "synthetic").memoryTurns == 0)
            let memory = AgentMemoryService(dbQueue: store.dbQueue)
            _ = try memory.execute(
                .object([
                    "target": .string("user"),
                    "operations": .array([.object(["action": .string("add"), "content": .string("User prefers Japanese")])]),
                ]),
                account: "synthetic",
                thread: thread,
                review: job.id
            )
            // A review finishing during the next user run must not acquire that run's provenance.
            let activeID = UUID.v7()
            _ = try store.enqueueRun(ChatRunRecord(
                id: activeID,
                threadID: thread,
                rootRunID: activeID,
                status: "running",
                input: "",
                effort: "medium",
                approvalMethod: "ask",
                createdAt: .now
            ))
            try await chat.learning.finishReview(job, status: "completed")
            try await chat.learning.finishReview(job, status: "completed")
            let notifications = try store.listItems(threadID: thread).filter { $0.data.contains("review_id") }
            #expect(notifications.count == 1)
            #expect(notifications.first?.runID == nil)
            let saved = try await store.dbQueue.read { try AgentReviewRecord.fetchOne($0, key: job.id) }
            #expect(saved?.snapshot.isEmpty == true && saved?.notified == true)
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

        @Test func simultaneousReviewsQueueSeparatelyAndPreserveLegacySnapshots() async throws {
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
            #expect(Set(jobs.map(\.kind)) == ["memory", "skill"])
            #expect(jobs.count == 2)
            #expect(jobs.allSatisfy { $0.model == nil && $0.effort == "medium" })
            #expect(try store.thread(id: thread, accountID: account).memoryTurns == 0)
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

        @Test(arguments: ["memory", "combined"], [true, false])
        func claimingQueuedMemoryReviewsRechecksDurableProvenance(kind: String, hasUserItem: Bool) async throws {
            let store = try store()
            let thread = UUID.v7().uuidString
            try store.createThread(ChatThreadRecord(id: thread, accountID: "synthetic", title: "test", createdAt: .now, updatedAt: .now))
            func append(_ origin: String, _ text: String) throws {
                var run = ChatRunRecord(
                    id: .v7(), threadID: thread, rootRunID: .v7(), status: "completed", input: "",
                    effort: "medium", approvalMethod: "ask", createdAt: .now
                )
                run.rootRunID = run.id
                run.origin = origin
                _ = try store.enqueueRun(run)
                try store.appendItems(
                    threadID: thread,
                    items: [.object(["type": .string("message"), "role": .string("user"), "content": .string(text)])], runID: run.id
                )
            }
            try append(hasUserItem ? "user" : "thread", "FIRST_ITEM")
            try append("thread", "MACHINE_ITEM")
            let snapshot = AgentLearningEngine.ReviewSnapshot(
                conversation: "FIRST_ITEM MACHINE_ITEM", arguments: [], environment: [:], memoryPrompt: nil
            )
            var legacy = try AgentReviewRecord(
                id: UUID.v7().uuidString, accountID: "synthetic", threadID: thread, kind: kind,
                snapshot: AgentLearningText.json(snapshot), model: nil, effort: "medium", status: "pending", createdAt: .now
            )
            legacy.throughSeq = 1
            let queued = legacy
            try await store.dbQueue.write { try queued.insert($0) }
            try append("user", "AFTER_SNAPSHOT")
            let chat = ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service, historyStore: store)
            if kind == "combined" {
                try await chat.learning.splitCombinedReview(legacy)
                legacy = try await store.dbQueue.read {
                    try #require(try AgentReviewRecord.fetchOne($0, sql: "SELECT * FROM agent_reviews WHERE kind='memory'"))
                }
            }
            let claimed = try #require(try await chat.learning.claimReview(legacy, kind: "memory"))
            let filtered = try JSONDecoder().decode(AgentLearningEngine.ReviewSnapshot.self, from: Data(claimed.snapshot.utf8))
            #expect(filtered.conversation.contains("FIRST_ITEM") == hasUserItem)
            #expect(!filtered.conversation.contains("MACHINE_ITEM") && !filtered.conversation.contains("AFTER_SNAPSHOT"))
            #expect(claimed.status == "running" && claimed.throughSeq == 1)
            #expect(try await chat.learning.claimReview(legacy, kind: "memory") == nil)
            if kind == "combined" {
                let skill = try await store.dbQueue.read {
                    try #require(try AgentReviewRecord.fetchOne($0, sql: "SELECT * FROM agent_reviews WHERE kind='skill'"))
                }
                #expect(skill.snapshot == legacy.snapshot)
            }
        }

        @Test(arguments: ["memory", "combined"])
        func emptyLegacyMemoryReviewCompletesWithoutDiscoveringModels(kind: String) async throws {
            let store = try store()
            let account = "empty-review-\(UUID())"
            let thread = UUID.v7().uuidString
            try store.createThread(ChatThreadRecord(id: thread, accountID: account, title: "test", createdAt: .now, updatedAt: .now))
            let snapshot = AgentLearningEngine.ReviewSnapshot(
                conversation: "legacy unknown origin",
                arguments: [],
                environment: [:],
                memoryPrompt: nil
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
            #expect(result?.status == "completed")
            #expect(pi.launches.all.isEmpty)
        }

        @Test func disabledReviewLaunchOmitsOnlyFrozenMemoryInjection() {
            let snapshot = AgentLearningEngine.ReviewSnapshot(
                conversation: "history",
                arguments: ["--system-prompt", "base", "--append-system-prompt", "custom"],
                environment: [:],
                memoryPrompt: "frozen memory"
            )
            #expect(snapshot.launchArguments(memoryEnabled: false) == snapshot.arguments)
            #expect(snapshot.launchArguments(memoryEnabled: true) == snapshot.arguments + ["--append-system-prompt", "frozen memory"])
        }

        @Test func reviewLaunchRechecksMemorySettingBeforeCreatingTheProcess() async throws {
            let pi = TestPiRuntime { _ in TestPiTransport() }
            let key = AgentLearningSettings.memoryKey(AppAccount.key)
            UserDefaults.standard.set(false, forKey: key)
            defer {
                UserDefaults.standard.removeObject(forKey: key)
                try? FileManager.default.removeItem(at: pi.rootURL)
            }
            await #expect(throws: (any Error).self) {
                try await pi.service.connect(
                    .init(mode: .chat, cwd: pi.rootURL, environment: ["DAHLIA_PI_MEMORY_ENABLED": "1"], profile: .review)
                )
            }
            #expect(pi.launches.all.isEmpty)
            await pi.service.shutdown()
        }

        @Test func reviewAuthorizationRejectsStaleAndCrossAccountPublications() async throws {
            let pi = TestPiRuntime { _ in TestPiTransport() }
            defer { try? FileManager.default.removeItem(at: pi.rootURL) }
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
            let payload: JSONValue = .object([
                "target": .string("user"),
                "operations": .array([.object(["action": .string("add"), "content": .string("Must not be saved")])]),
            ])
            let result = try memory.execute(payload, account: "local", thread: thread, review: review.id, authorize: authorize)
            #expect(result.objectValue?["success"] == .bool(false))
            #expect(try memory.entries(account: "local").isEmpty)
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
