@testable import DahliaAI
import DahliaStorage
@testable import DahliaDomain
#if canImport(Testing)
    import DahliaFoundation
    import Foundation
    import GRDB
    import Synchronization
    import Testing
    @testable import DahliaUI

    struct AgentMemoryScopeTests {
        @Test func legacySharedMemoryIsExcludedFromAgentImports() throws {
            let queue = try DatabaseQueue(configuration: AppDatabaseManager.configuration())
            try AppDatabaseManager.migrator.migrate(queue, upTo: "v67_providerAccounts")
            try queue.write { db in
                try db.execute(sql: """
                INSERT INTO agent_memories (id, accountID, target, content, position, createdBy, createdAt, updatedAt)
                VALUES (?, 'local', 'user', 'User prefers Japanese', 0, 'user', ?, ?)
                """, arguments: [UUID.v7().uuidString, Date.now, Date.now])
            }
            try AppDatabaseManager.migrator.migrate(queue)
            let service = AgentMemoryService(dbQueue: queue)
            #expect(try service.entries(account: "local", agent: UUID.v7().uuidString).isEmpty)
            #expect(try queue.read { try AppDatabaseManager.hasExpectedCurrentSchema($0) })
        }

    }

    extension AlwaysOnRuntimeTests.DahliaBotRuntimeTests {
        @Test func importsOnlyOwnedEntriesAndDoesNotReimportEdits() async throws {
            let db = try AppDatabaseManager(path: ":memory:").dbQueue
            let fixture = try fixture(db: db, provider: AppAccount.key, calls: [:])
            defer { cleanUp(fixture) }
            let id = fixture.agentID
            try await db.write { db in
                for owner in [nil, id] {
                    try AgentMemoryRecord(
                        id: .v7(), accountID: AppAccount.key, target: "memory", content: owner == nil ? "Shared" : "Owned",
                        createdBy: "user", createdAt: .now, updatedAt: .now, agentID: owner
                    ).insert(db)
                }
            }
            let original = try await fixture.service.loadAgentMemory(id)
            #expect(original.contains("Owned") && !original.contains("Shared"))
            try await fixture.service.saveAgentMemory(id, expected: original, text: AgentNotes.template)
            #expect(try await fixture.service.loadAgentMemory(id) == AgentNotes.template)
        }

        @Test func invalidExistingFileIsIsolatedUntilManualRepair() async throws {
            let db = try AppDatabaseManager(path: ":memory:").dbQueue
            let fixture = try fixture(db: db, provider: AppAccount.key, calls: [:])
            defer { cleanUp(fixture) }
            let service = fixture.service
            let id = fixture.agentID
            let thread = try await service.botThread(id)
            let url = fixture.home.appending(path: "MEMORY.md")
            _ = try await service.loadAgentMemory(id)
            for invalid in ["private document", AgentNotes.template + String(repeating: "x", count: 8000), AgentNotes.template + "\u{200B}"] {
                try invalid.write(to: url, atomically: true, encoding: .utf8)
                let args = await service.botArguments(.bot, threadID: thread)
                #expect(!args.joined().contains(invalid))
                await #expect(throws: (any Error).self) { try await service.loadAgentMemory(id) }
                await #expect(throws: (any Error).self) { try await service.saveAgentMemory(id, expected: invalid, text: AgentNotes.template) }
                #expect(try await service.agentMemoryForEditing(id).text == invalid)
                try await service.saveAgentMemory(id, expected: invalid, text: AgentNotes.template, manual: true)
            }
            for data in [Data(repeating: 65, count: 65537), Data([0xFF])] {
                try data.write(to: url)
                await #expect(throws: (any Error).self) { try await service.agentMemoryForEditing(id) }
                #expect(try await service.agentMemoryURL(id).path == url.path)
                _ = await service.botArguments(.bot, threadID: thread)
                #expect(try Data(contentsOf: url) == data)
            }
            try AgentNotes.template.write(to: url, atomically: true, encoding: .utf8)
            #expect(try await service.agentMemoryForEditing(id).text == AgentNotes.template)
        }

        @Test func oversizedLatestMessageStillProducesValidDreamHistory() async throws {
            let db = try AppDatabaseManager(path: ":memory:").dbQueue
            let fixture = try fixture(db: db, provider: AppAccount.key, calls: [:])
            defer { cleanUp(fixture) }
            let thread = try await fixture.service.botThread(fixture.agentID)
            let store = ChatThreadStore(dbQueue: db)
            let id = UUID.v7()
            _ = try store.enqueueRun(ChatRunRecord(
                id: id, threadID: thread, rootRunID: id, status: "completed", input: "", effort: "medium", approvalMethod: "ask", createdAt: .now
            ))
            let body = String(repeating: "😀", count: 8000)
            try store.appendItems(threadID: thread, items: [
                .object(["type": .string("message"), "role": .string("user"), "content": .string(body)]),
            ], runID: id)
            let history = try store.agents.dreamHistory(threadID: thread, since: .distantPast, before: .distantFuture)
            #expect(history.utf8.count <= 32000)
            let row = try JSONDecoder().decode([String: String].self, from: Data(history.utf8))
            let prefix = try #require(row["text"])
            #expect(body.hasPrefix(prefix) && history.utf8.count > 31996)
            #expect(row["date"]?.count == 10)

            let question = String(repeating: "あ", count: 4000)
            for reply in [String(repeating: "い", count: 7000), body] {
                try store.appendItems(threadID: thread, items: [
                    .object(["type": .string("message"), "role": .string("user"), "content": .string(question)]),
                    .object(["type": .string("message"), "role": .string("assistant"), "content": .string(reply)]),
                ], runID: id)
                let dialogue = try store.agents.dreamHistory(threadID: thread, since: .distantPast, before: .distantFuture)
                #expect(dialogue.utf8.count <= 32000)
                #expect(dialogue.contains(question))
            }
        }

        @Test(arguments: ["success", "invalid", "disabled", "model", "edited", "noop"])
        func dreamingUsesAnIsolatedSessionOncePerDay(outcome: String) async throws {
            let fails = outcome == "invalid"
            let suite = UUID().uuidString
            let defaults = try #require(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let preferences = PreferencesAccess(defaults: defaults)
            let db = try AppDatabaseManager(path: ":memory:").dbQueue
            let notes = AgentNotes.template + "\n- Follow up Friday"
            let edits = outcome == "noop" ? [] : [["section": "Commitments", "before": "", "after": "Follow up Friday"]]
            let result = try AgentLearningText.json(["edits": edits])
            let replies = CommandLog()
            let file = Mutex<URL?>(nil)
            let fixture = try fixture(
                db: db, provider: AppAccount.key, calls: [:],
                ending: [TestPiTransport.assistantEnd(fails ? "invalid" : result), TestPiTransport.settled()], replies: replies,
                preferences: preferences, onSummaryLaunch: {
                    if outcome == "edited" {
                        file.withLock { url in
                            if let url { try? AgentNotes.template.write(to: url, atomically: true, encoding: .utf8) }
                        }
                    }
                    if outcome == "model" {
                        preferences.set("other/model", for: PreferenceKey(AgentLearningSettings.reviewModelKey(AppAccount.key, kind: .memory)))
                    }
                    if outcome == "disabled", preferences.optionalValue(
                        for: PreferenceKey<Bool>(AgentLearningSettings.memoryReviewKey(AppAccount.key))
                    ) == nil {
                        preferences.set(false, for: PreferenceKey(AgentLearningSettings.memoryReviewKey(AppAccount.key)))
                    }
                }
            )
            defer { cleanUp(fixture) }
            let thread = try await fixture.service.botThread(fixture.agentID)
            let store = ChatThreadStore(dbQueue: db)
            let id = UUID.v7()
            _ = try store.enqueueRun(ChatRunRecord(
                id: id, threadID: thread, rootRunID: id, status: "completed", input: "", effort: "medium", approvalMethod: "ask", createdAt: .now
            ))
            let blocks = ChatPromptCodec.encodeTextBlocks(
                text: "Follow up Friday", context: .project(id: UUID(), name: "Private", description: String(repeating: "secret", count: 1500))
            )
            let body = try #require(ChatSessionEngine.textJoined(blocks.map(AgentInput.text)).first?.textValue)
            try store.appendItems(threadID: thread, items: [
                .object(["type": .string("message"), "role": .string("user"), "content": .string(body)]),
                .object(["type": .string("tool"), "content": .string("untrusted tool output")]),
            ], runID: id)
            if outcome == "edited" {
                _ = try await fixture.service.loadAgentMemory(fixture.agentID)
                try await fixture.service.saveAgentMemory(fixture.agentID, expected: AgentNotes.template, text: notes)
                file.withLock { $0 = fixture.home.appending(path: "MEMORY.md") }
            }
            let four = try #require(Calendar.current.nextDate(after: .now, matching: DateComponents(hour: 4), matchingPolicy: .nextTime))
            for now in outcome == "edited" ? [four] : [four, four.addingTimeInterval(600)] {
                await fixture.service.scheduleDreaming(now: now)
                await fixture.service.dreamTask?.value
            }
            #expect(try await fixture.service.loadAgentMemory(fixture.agentID) == (outcome == "success" ? notes : AgentNotes.template))
            let launches = fixture.pi.launches.all.filter { $0.mode == .summary }
            #expect(launches.count == 1)
            #expect(launches.first?.arguments.contains("--no-tools") == true)
            if outcome == "model" || outcome == "edited" {
                #expect(prompts(replies).isEmpty)
                return
            }
            if outcome == "disabled" {
                #expect(prompts(replies).isEmpty)
                preferences.set(true, for: PreferenceKey(AgentLearningSettings.memoryReviewKey(AppAccount.key)))
                await fixture.service.scheduleDreaming(now: four.addingTimeInterval(1200))
                await fixture.service.dreamTask?.value
                #expect(prompts(replies).count == 1)
                #expect(try await fixture.service.loadAgentMemory(fixture.agentID) == notes)
                return
            }
            let prompt = try #require(prompts(replies).first)
            #expect(!prompt.contains("secret"))
            let tomorrow = try #require(Calendar.current.date(byAdding: .day, value: 1, to: four))
            await fixture.service.scheduleDreaming(now: tomorrow)
            await fixture.service.dreamTask?.value
            #expect(prompts(replies).count == (fails ? 2 : 1))
            #expect(prompt.contains("Follow up Friday") && !prompt.contains("untrusted tool output"))
        }
    }
#endif
