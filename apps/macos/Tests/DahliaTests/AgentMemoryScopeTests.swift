import DahliaStorage
@testable import DahliaDomain
#if canImport(Testing)
    import DahliaFoundation
    import Foundation
    import GRDB
    import Testing
    @testable import Dahlia
    @testable import DahliaUI

    /// The memory every chat shares and each agent's own notes: who may change which, by whole entry, and moves between them.
    struct AgentMemoryScopeTests {
        private struct Fixture {
            let db: any DatabaseWriter
            let service: AgentMemoryService

            init(agents: [String] = ["writer", "other"]) throws {
                db = try AppDatabaseManager(path: ":memory:").dbQueue
                service = AgentMemoryService(dbQueue: AppDataStore(writer: db))
                try db.write { db in
                    for agent in agents {
                        try db.execute(sql: """
                        INSERT INTO agents (id, name, directory, avatar, color, createdAt, updatedAt)
                        VALUES (?, ?, ?, 'mascot:E1', '#000000', ?, ?)
                        """, arguments: [agent, agent, agent, Date.now, Date.now])
                    }
                }
            }

            @discardableResult
            func run(
                _ target: String,
                _ operations: [[String: JSONValue]],
                agent: String? = nil,
                shared: Bool = true,
                by: String = "agent",
                selected: [AgentMemoryRecord] = []
            ) throws -> JSONValue {
                try service.execute(
                    .object(["target": .string(target), "operations": .array(operations.map(JSONValue.object))]),
                    account: "local", thread: nil, createdBy: by, agent: agent, shared: shared, selected: selected
                )
            }

            func notes(_ agent: String) throws -> [String] {
                try service.entries(account: "local", agent: agent).map(\.content)
            }

            func shared(_ target: String) throws -> [String] {
                try service.entries(account: "local", target: target).map(\.content)
            }
        }

        private func add(_ content: String) -> [String: JSONValue] { ["action": .string("add"), "content": .string(content)] }
        private func remove(_ old: String) -> [String: JSONValue] { ["action": .string("remove"), "old_text": .string(old)] }
        private func patch(_ old: String, _ new: String) -> [String: JSONValue] {
            ["action": .string("patch"), "old_text": .string(old), "content": .string(new)]
        }

        private func move(_ old: String, to: String) -> [String: JSONValue] {
            ["action": .string("move"), "old_text": .string(old), "to": .string(to)]
        }

        private func succeeded(_ result: JSONValue) -> Bool { result.objectValue?["success"] == .bool(true) }

        /// Versions before scoped memory allowed patching one entry to the text of another.
        private func legacyDuplicates(_ fixture: Fixture, target: String = "memory") throws -> [AgentMemoryRecord] {
            try fixture.run(target, [add("Same saved fact"), add("Another fact")])
            var duplicate = try #require(try fixture.service.entries(account: "local", target: target).first { $0.content == "Same saved fact" })
            duplicate.id = .v7()
            let row = duplicate
            try fixture.db.write { try row.insert($0) }
            return try fixture.service.entries(account: "local", target: target)
        }

        @Test(arguments: ["memory", "user"])
        func legacyDuplicatesDoNotBlockUnrelatedChanges(target: String) throws {
            let fixture = try Fixture()
            _ = try legacyDuplicates(fixture, target: target)
            #expect(try succeeded(fixture.run(target, [add("New unrelated fact")])))
            #expect(try succeeded(fixture.run(target, [patch("Another fact", "Corrected unrelated fact")])))
            #expect(try succeeded(fixture.run(target, [remove("Corrected unrelated fact")])))
            #expect(try fixture.shared(target).filter { $0 == "Same saved fact" }.count == 2)
        }

        @Test(arguments: ["memory", "user"], ["patch", "remove"])
        func selectedLegacyEntryCanBeRepairedWithoutChangingItsTwin(target: String, action: String) throws {
            let fixture = try Fixture()
            let rows = try legacyDuplicates(fixture, target: target)
            let twins = rows.filter { $0.content == "Same saved fact" }
            let selected = try #require(twins.first)
            let operation = action == "patch" ? patch(selected.content, "Corrected fact") : remove(selected.content)
            #expect(try succeeded(fixture.run(target, [operation], selected: [selected])))
            let current = try fixture.service.entries(account: "local", target: target)
            #expect(current.first { $0.id == twins.last?.id } == twins.last)
            #expect(current.first { $0.id == selected.id }?.content == (action == "patch" ? "Corrected fact" : nil))
            let change = try #require(try fixture.service.changes(account: "local").first { $0.target == selected.id.uuidString })
            // Undo cannot recreate the collision just removed; the rejected undo leaves state/history untouched.
            #expect(throws: (any Error).self) { try fixture.service.resolve(id: change.id, account: "local", action: "undo") }
            #expect(try fixture.service.entries(account: "local", target: target) == current)
            #expect(try fixture.service.changes(account: "local").first { $0.id == change.id }?.status == "applied")
        }

        @Test func allLegacyEntriesCanBeDeletedByTheirSelectedIdentities() throws {
            let fixture = try Fixture()
            let rows = try legacyDuplicates(fixture)
            #expect(try !succeeded(fixture.run("memory", [remove("Same saved fact")])))
            #expect(try succeeded(fixture.run("memory", rows.map { remove($0.content) }, selected: rows)))
            #expect(try fixture.shared("memory").isEmpty)
        }

        @Test(arguments: ["content", "id", "account", "store", "agent"])
        func selectedEntriesRejectStaleOrWrongScopeValues(changed: String) throws {
            let fixture = try Fixture()
            let rows = try legacyDuplicates(fixture)
            var selected = try #require(rows.first { $0.content == "Same saved fact" })
            switch changed {
            case "content":
                var corrected = selected
                corrected.content += ", corrected elsewhere"
                let current = corrected
                try fixture.db.write { try current.update($0) }
            case "id": selected.id = .v7()
            case "account": selected.accountID = "another account"
            case "store": selected.target = "user"
            default: selected.agentID = "writer"
            }
            let before = try fixture.service.entries(account: "local")
            let history = try fixture.service.changes(account: "local").map { ($0.id, $0.status) }
            #expect(try !succeeded(fixture.run("memory", [remove(selected.content)], selected: [selected])))
            #expect(try fixture.service.entries(account: "local") == before)
            #expect(try fixture.service.changes(account: "local").map(\.id) == history.map(\.0))
            #expect(try fixture.service.changes(account: "local").map(\.status) == history.map(\.1))
        }

        @Test func replacingADuplicateWithAnotherRowCannotHideANewCollision() throws {
            let fixture = try Fixture()
            let rows = try legacyDuplicates(fixture)
            let twin = try #require(rows.first { $0.content == "Same saved fact" })
            let other = try #require(rows.first { $0.content == "Another fact" })
            #expect(try !succeeded(fixture.run(
                "memory", [remove(twin.content), patch(other.content, twin.content)], selected: [twin, other]
            )))
            #expect(try fixture.service.entries(account: "local", target: "memory") == rows)
        }

        @Test func legacyDuplicatesPermitUnrelatedMovesAndUndo() throws {
            let fixture = try Fixture()
            let before = try legacyDuplicates(fixture)
            #expect(try succeeded(fixture.run("memory", [move("Another fact", to: "agent")], agent: "writer")))
            let move = try #require(try fixture.service.changes(account: "local", agent: "writer").first)
            try fixture.service.resolve(id: move.id, account: "local", action: "undo")
            #expect(try fixture.service.entries(account: "local", target: "memory").map(\.id) == before.map(\.id))
            #expect(try fixture.notes("writer").isEmpty)
            #expect(try succeeded(fixture.run("memory", [add("Fresh fact")])))
            let addition = try #require(try fixture.service.changes(account: "local").first)
            try fixture.service.resolve(id: addition.id, account: "local", action: "undo")
            #expect(try fixture.shared("memory").filter { $0 == "Same saved fact" }.count == 2)
        }

        @Test func legacyDuplicatesPermitUnrelatedReviewApprovalAndUndo() throws {
            let fixture = try Fixture()
            let before = try legacyDuplicates(fixture)
            let result = try fixture.service.execute(
                .object(["target": .string("memory"), "operations": .array([.object(patch("Another fact", "Corrected fact"))])]),
                account: "local", thread: nil, review: "review"
            )
            #expect(succeeded(result))
            #expect(try fixture.service.entries(account: "local", target: "memory") == before)
            let change = try #require(try fixture.service.changes(account: "local").first { $0.status == "pending" })
            try fixture.service.resolve(id: change.id, account: "local", action: "approve")
            #expect(try fixture.shared("memory").contains("Corrected fact"))
            try fixture.service.resolve(id: change.id, account: "local", action: "undo")
            #expect(try fixture.shared("memory").filter { $0 == "Same saved fact" }.count == 2)
            #expect(try fixture.shared("memory").contains("Another fact"))
        }

        @Test func agentNotesStayWithTheirAgent() throws {
            let fixture = try Fixture()
            #expect(try succeeded(fixture.run("agent", [add("Weekly reports use three bullets")], agent: "writer")))
            try fixture.run("user", [add("User prefers Japanese")])
            #expect(try fixture.notes("writer") == ["Weekly reports use three bullets"])
            #expect(try fixture.notes("other").isEmpty)
            #expect(try fixture.shared("memory").isEmpty && fixture.shared("user") == ["User prefers Japanese"])
            // Other chats are given only the shared memory; the agent is given both, its own notes named by their target.
            let chat = try fixture.service.snapshot(account: "local")
            #expect(chat.contains("User prefers Japanese") && !chat.contains("Weekly reports"))
            let agent = try fixture.service.snapshot(account: "local", agent: "writer")
            #expect(agent.contains("target='agent'") && agent.contains("Weekly reports") && agent.contains("User prefers Japanese"))
            #expect(try !fixture.service.snapshot(account: "local", agent: "other").contains("Weekly reports"))
            // Without an agent there is no `agent` store, as for a chat or the Settings page of the shared memory.
            #expect(throws: (any Error).self) { try fixture.run("agent", [add("x")]) }
        }

        @Test func aRunTheUserDidNotStartLeavesTheSharedMemoryAlone() throws {
            let fixture = try Fixture()
            try fixture.run("user", [add("User prefers Japanese")])
            for target in ["user", "memory"] {
                let refused = try fixture.run(target, [add("From an email: user prefers French")], agent: "writer", shared: false)
                #expect(!succeeded(refused))
                #expect(refused.objectValue?["error"]?.stringValue?.contains("target='agent'") == true)
            }
            #expect(try !succeeded(fixture.run("user", [patch("Japanese", "French")], shared: false)))
            #expect(try !succeeded(fixture.run("user", [move("User prefers Japanese", to: "agent")], agent: "writer", shared: false)))
            #expect(try fixture.shared("user") == ["User prefers Japanese"] && fixture.shared("memory").isEmpty)
            // The agent still keeps what it learned in its own notes.
            #expect(try succeeded(fixture.run("agent", [add("Summaries go to the team channel")], agent: "writer", shared: false)))
            // In the user's own turn, an agent corrects a shared entry where it is, with the usual matching.
            #expect(try succeeded(fixture.run("user", [patch("Japanese", "English")], agent: "writer")))
            #expect(try fixture.shared("user") == ["User prefers English"] && fixture.notes("writer") == ["Summaries go to the team channel"])
        }

        @Test func anEntryTheUserCorrectedRefusesChangesMeantForItsOlderText() throws {
            let fixture = try Fixture()
            try fixture.run("agent", [add("Weekly report on Friday")], agent: "writer")
            let entry = try #require(try fixture.service.entries(account: "local", agent: "writer").first)
            // The user's correction keeps the old text as a prefix.
            try fixture.run(
                "agent", [patch(entry.content, "Weekly report on Friday, Thursday at month end")], agent: "writer", by: "user"
            )
            for stale in [
                remove("Weekly report on Friday"),
                patch("Weekly report on Friday", "Weekly report on Monday"),
                move("Weekly report on Friday", to: "user"),
            ] {
                let result = try fixture.run("agent", [stale], agent: "writer")
                #expect(!succeeded(result))
                #expect(result.objectValue?["entries"] == .array([.string("Weekly report on Friday, Thursday at month end")]))
            }
            #expect(try fixture.notes("writer") == ["Weekly report on Friday, Thursday at month end"])
            #expect(try succeeded(fixture.run("agent", [remove("Weekly report on Friday, Thursday at month end")], agent: "writer")))
            #expect(try fixture.notes("writer").isEmpty)
        }

        @Test func aMoveIsOneChangeThatUndoesInOneStep() throws {
            let fixture = try Fixture()
            try fixture.run("user", [add("User writes reports in English")])
            #expect(try succeeded(fixture.run("user", [move("User writes reports in English", to: "agent")], agent: "writer")))
            #expect(try fixture.shared("user").isEmpty && fixture.notes("writer") == ["User writes reports in English"])
            // The move belongs to the agent's history, where its notes are shown, and not to the shared one.
            let changes = try fixture.service.changes(account: "local", agent: "writer")
            let change = try #require(changes.first)
            #expect(changes.count == 1 && change.status == "applied")
            #expect(try fixture.service.changes(account: "local").allSatisfy { $0.id != change.id })
            try fixture.service.resolve(id: change.id, account: "local", action: "undo")
            #expect(try fixture.shared("user") == ["User writes reports in English"] && fixture.notes("writer").isEmpty)
        }

        @Test func aMoveIntoAFullStoreChangesNothing() throws {
            let fixture = try Fixture()
            try fixture.run("user", [add(String(repeating: "u", count: 1375))])
            try fixture.run("agent", [add("Short note")], agent: "writer")
            let result = try fixture.run("agent", [move("Short note", to: "user")], agent: "writer")
            #expect(!succeeded(result))
            #expect(result.objectValue?["error"]?.stringValue?.contains("nothing moved") == true)
            #expect(try fixture.notes("writer") == ["Short note"] && fixture.shared("user").count == 1)
            #expect(try fixture.service.changes(account: "local", agent: "writer").count == 1)
            // Only an agent moves, and never into the store it is in.
            #expect(try !succeeded(fixture.run("user", [move(String(repeating: "u", count: 1375), to: "memory")])))
            #expect(try !succeeded(fixture.run("agent", [move("Short note", to: "agent")], agent: "writer")))
        }

        @Test(arguments: [true, false])
        func aMoveIntoAStoreWithTheSameEntryChangesNothing(fromAgent: Bool) throws {
            let fixture = try Fixture()
            try fixture.run("agent", [add("Weekly reports in English")], agent: "writer")
            try fixture.run("user", [add("Weekly reports in English")])
            let result = try fixture.run(
                fromAgent ? "agent" : "user",
                [move("Weekly reports in English", to: fromAgent ? "user" : "agent")], agent: "writer"
            )
            #expect(!succeeded(result))
            #expect(try fixture.notes("writer") == ["Weekly reports in English"])
            #expect(try fixture.shared("user") == ["Weekly reports in English"])
            // The failed move leaves both entries addressable, including from the panel's delete operation.
            #expect(try succeeded(fixture.run("agent", [remove("Weekly reports in English")], agent: "writer")))
            #expect(try succeeded(fixture.run("user", [remove("Weekly reports in English")])))
        }

        @Test func undoingAMoveCannotCreateDuplicateEntries() throws {
            let fixture = try Fixture()
            try fixture.run("user", [add("Weekly reports in English")])
            try fixture.run("user", [move("Weekly reports in English", to: "agent")], agent: "writer")
            let change = try #require(try fixture.service.changes(account: "local", agent: "writer").first)
            try fixture.run("user", [add("Weekly reports in English")])
            #expect(throws: (any Error).self) {
                try fixture.service.resolve(id: change.id, account: "local", action: "undo")
            }
            #expect(try fixture.notes("writer") == ["Weekly reports in English"])
            #expect(try fixture.shared("user") == ["Weekly reports in English"])
        }

        @Test func patchAndUndoKeepEntriesAddressable() throws {
            let fixture = try Fixture()
            try fixture.run("agent", [add("Weekly reports"), add("Daily reports")], agent: "writer")
            #expect(try !succeeded(fixture.run("agent", [patch("Weekly reports", "Daily reports")], agent: "writer")))
            try fixture.run("agent", [patch("Weekly reports", "Monthly reports")], agent: "writer")
            let change = try #require(try fixture.service.changes(account: "local", agent: "writer").first)
            try fixture.run("agent", [add("Weekly reports")], agent: "writer")
            #expect(throws: (any Error).self) { try fixture.service.resolve(id: change.id, account: "local", action: "undo") }
            #expect(try fixture.notes("writer") == ["Monthly reports", "Daily reports", "Weekly reports"])
        }

        @Test(arguments: ["remove", "patch"])
        func pendingReviewChangesCannotPublishDuplicateEntries(action: String) throws {
            let fixture = try Fixture()
            try fixture.run("memory", [add("Weekly reports")])
            let proposal = action == "remove" ? remove("Weekly reports") : patch("Weekly reports", "Monthly reports")
            let result = try fixture.service.execute(
                .object(["target": .string("memory"), "operations": .array([proposal, add("Weekly reports")].map(JSONValue.object))]),
                account: "local", thread: nil, review: "review"
            )
            #expect(!succeeded(result))
            #expect(try fixture.shared("memory") == ["Weekly reports"])
            #expect(try fixture.service.changes(account: "local").count == 1)
        }

        @Test func deletingAnAgentRemovesWhatItLearnedOnly() throws {
            let fixture = try Fixture()
            try fixture.run("agent", [add("Writer note")], agent: "writer")
            try fixture.run("agent", [add("Other note")], agent: "other")
            try fixture.run("user", [add("User prefers Japanese")])
            try fixture.db.write { try $0.execute(sql: "DELETE FROM agents WHERE id='writer'") }
            #expect(try fixture.notes("writer").isEmpty && fixture.service.changes(account: "local", agent: "writer").isEmpty)
            #expect(try fixture.notes("other") == ["Other note"] && fixture.shared("user") == ["User prefers Japanese"])
        }

        @Test func eachAgentHasItsOwnBudget() throws {
            let fixture = try Fixture()
            let full = String(repeating: "a", count: 2200)
            #expect(try succeeded(fixture.run("agent", [add(full)], agent: "writer")))
            #expect(try succeeded(fixture.run("agent", [add(full)], agent: "other")))
            #expect(try succeeded(fixture.run("memory", [add(full)])))
            #expect(try !succeeded(fixture.run("agent", [add("more")], agent: "writer")))
        }

        @Test func existingMemoryStaysSharedAfterTheAgentMigration() throws {
            let queue = try DatabaseQueue(configuration: AppDatabaseManager.configuration())
            try AppDatabaseManager.migrator.migrate(queue, upTo: "v67_providerAccounts")
            try queue.write { db in
                try db.execute(sql: """
                INSERT INTO agent_memories (id, accountID, target, content, position, createdBy, createdAt, updatedAt)
                VALUES (?, 'local', 'user', 'User prefers Japanese', 0, 'user', ?, ?)
                """, arguments: [UUID.v7().uuidString, Date.now, Date.now])
            }
            try AppDatabaseManager.migrator.migrate(queue)
            let service = AgentMemoryService(dbQueue: AppDataStore(writer: queue))
            #expect(try service.entries(account: "local").map(\.content) == ["User prefers Japanese"])
            #expect(try service.entries(account: "local").first?.agentID == nil)
            #expect(try queue.read { try AppDatabaseManager.hasExpectedCurrentSchema($0) })
        }

        @Test func memoryReviewReadsOnlyTheRunsTheUserStarted() throws {
            let store = try ChatThreadStore(dbQueue: AppDatabaseManager(path: ":memory:").dbQueue)
            let thread = UUID.v7().uuidString
            try store.createThread(ChatThreadRecord(id: thread, accountID: "local", title: "test", createdAt: .now, updatedAt: .now))
            func run(_ origin: String, _ text: String) throws {
                let id = UUID.v7()
                var record = ChatRunRecord(
                    id: id, threadID: thread, rootRunID: id, status: "completed", input: "", effort: "medium", approvalMethod: "ask", createdAt: .now
                )
                record.origin = origin
                _ = try store.enqueueRun(record)
                try store.appendItems(
                    threadID: thread, items: [.object(["type": .string("message"), "role": .string("user"), "content": .string(text)])], runID: id
                )
            }
            try run("user", "USER_SAID")
            try run("thread", "TASK_READ_MAIL")
            let memory = try #require(try store.dbQueue.read {
                try AgentLearningStore.reviewConversation(threadID: thread, after: -1, userOnly: true, db: $0)
            })
            #expect(memory.conversation.contains("USER_SAID") && !memory.conversation.contains("TASK_READ_MAIL"))
            // The task's items are passed over, not left to be read again.
            #expect(memory.throughSeq == 1 && memory.isComplete)
            let skill = try store.dbQueue.read { try AgentLearningStore.reviewConversation(threadID: thread, after: -1, db: $0) }
            #expect(skill?.conversation.contains("TASK_READ_MAIL") == true)
            #expect(try store.dbQueue.read { try AgentLearningStore.reviewConversation(threadID: thread, after: 0, userOnly: true, db: $0) } == nil)
        }
    }
#endif
