import DahliaStorage
@testable import DahliaAI
@testable import DahliaDomain
@testable import DahliaUI
#if canImport(Testing)
    import DahliaFoundation
    import Foundation
    import GRDB
    import Testing

    extension AlwaysOnRuntimeTests.DahliaBotRuntimeTests {
        private func deletingOrchestrator(
            _ fixture: Fixture, trash: @escaping @Sendable (URL) throws -> URL
        ) async -> AgentOrchestrator {
            await AgentOrchestrator(
                chat: fixture.service, store: AgentDirectoryStore(database: fixture.db), runtime: fixture.service.adapters.orchestration,
                agentLocator: PiAgentDirectoryLocator(applicationSupportURL: fixture.pi.rootURL), mcpSettings: { fixture.settings },
                initializeAgentHome: { try AgentHome.create($0, agent: $1, soul: $2) },
                waitForIntakeTimeout: {}, trashAgentHome: trash
            )
        }

        @Test(arguments: ["keep", "trash", "trashFailure", "databaseFailure", "restoreFailure", "legacy", "missing"])
        func deletingAgentHandlesHomeAndFailures(outcome: String) async throws {
            let db = try AppDatabaseManager(path: ":memory:").dbQueue
            let fixture = try fixture(db: db, provider: AppAccount.key, calls: [:])
            defer { cleanUp(fixture) }
            try fixture.inbox.setPaused(true)
            let original = await fixture.service.orchestrator
            let agent = try await original.createAgent(name: "Account Analyst", avatar: "mascot:E1", color: "#b3dbf4", soul: "Keep my soul")
            let thread = try #require(agent.threadID)
            let fails = ["trashFailure", "databaseFailure", "restoreFailure"].contains(outcome)
            let store = ChatThreadStore(dbQueue: db)
            let queued = try store.enqueueRun(ChatRunRecord(
                id: .v7(), threadID: thread, rootRunID: .v7(), status: "queued", input: "Later", effort: "medium",
                approvalMethod: "ask", createdAt: .now
            ))
            if fails { _ = try await fixture.service.connection(threadID: thread) }
            let locator = PiAgentDirectoryLocator(applicationSupportURL: fixture.pi.rootURL)
            let home = locator.agentHomeURL(agent.directory)
            let trash = fixture.pi.rootURL.appending(path: "Trash")
            try "User work".write(to: home.appending(path: "result.txt"), atomically: true, encoding: .utf8)
            let source: URL
            if outcome == "legacy" {
                source = locator.legacyAgentsURL.appending(path: agent.directory)
                try FileManager.default.createDirectory(at: source.deletingLastPathComponent(), withIntermediateDirectories: true)
                try FileManager.default.moveItem(at: home, to: source)
            } else {
                source = home
            }
            if outcome == "missing" { try FileManager.default.removeItem(at: home) }
            let orchestrator = await deletingOrchestrator(fixture) { url in
                #expect(outcome != "keep" && outcome != "missing")
                #expect(url == source)
                // Filesystem work must not hold the shared database writer.
                try db.write { try $0.execute(sql: "CREATE TABLE deletion_writer_probe(id INTEGER)") }
                if outcome == "trashFailure" { throw CocoaError(.fileWriteNoPermission) }
                try FileManager.default.moveItem(at: url, to: trash)
                if outcome == "databaseFailure" || outcome == "restoreFailure" {
                    try db.write {
                        try $0.execute(sql: """
                        CREATE TRIGGER fail_agent_deletion BEFORE DELETE ON agents
                        BEGIN SELECT RAISE(ABORT, 'test failure'); END;
                        """)
                    }
                }
                if outcome == "restoreFailure" { try "Foreign".write(to: home, atomically: true, encoding: .utf8) }
                return trash
            }
            if fails {
                await #expect(throws: (any Error).self) { try await orchestrator.deleteAgent(agent.id, trashHome: true) }
                #expect(try await fixture.service.agent(agent.id).id == agent.id)
                #expect(try await fixture.service.loadThread(id: thread).isReadOnly == false)
                #expect(try store.run(id: queued.id)?.status == "queued")
                #expect(try store.run(id: queued.id)?.suppressAutomaticNotification == false)
                let saved = outcome == "restoreFailure" ? trash : home
                #expect(AgentHome.soulFile(saved) == "Keep my soul")
                #expect(try String(contentsOf: saved.appending(path: "result.txt"), encoding: .utf8) == "User work")
                if outcome != "restoreFailure" { #expect(!FileManager.default.fileExists(atPath: trash.path)) }
                // A failed attempt releases the home guard, so the surviving agent can be used again.
                if outcome == "trashFailure" || outcome == "databaseFailure" { _ = try await fixture.service.botHome(agent) }
            } else {
                if outcome == "keep" {
                    try await orchestrator.deleteAgent(agent.id)
                } else {
                    try await orchestrator.deleteAgent(agent.id, trashHome: true)
                }
                #expect(try await fixture.service.loadThread(id: thread).isReadOnly)
                #expect(try store.run(id: queued.id)?.status == "interrupted")
                #expect(FileManager.default.fileExists(atPath: source.path) == (outcome == "keep"))
                if outcome == "trash" || outcome == "legacy" {
                    #expect(AgentHome.soulFile(trash) == "Keep my soul")
                    #expect(try String(contentsOf: trash.appending(path: "result.txt"), encoding: .utf8) == "User work")
                }
                let replacement = try await original.createAgent(name: agent.name, avatar: agent.avatar, color: agent.color, soul: "New soul")
                #expect(replacement.directory == (outcome == "keep" ? "account-analyst-2" : "account-analyst"))
            }
        }

        @Test(arguments: ["queued", "running", "waitingForUser"])
        func homeDeletionRefusesActiveHelpersOfLegacyAgents(status: String) async throws {
            let db = try AppDatabaseManager(path: ":memory:").dbQueue
            let fixture = try fixture(db: db, provider: AppAccount.key, calls: [:])
            defer { cleanUp(fixture) }
            try fixture.inbox.setPaused(true)
            try AgentDirectoryStore(database: db).updateSettings(fixture.agentID) { $0.workspaceScope = nil }
            let thread = try await fixture.service.botThread(fixture.agentID)
            let child = UUID.v7().uuidString
            let store = ChatThreadStore(dbQueue: db)
            try store.createThread(ChatThreadRecord(id: child, accountID: AppAccount.key, title: "Helper", createdAt: .now, updatedAt: .now))
            try store.setParent(child, parentID: thread, accountID: AppAccount.key)
            try await db.write { db in
                try ChatRunRecord(
                    id: .v7(), threadID: child, rootRunID: .v7(), status: status, input: "Work", effort: "medium",
                    approvalMethod: "ask", createdAt: .now
                ).insert(db)
            }
            let orchestrator = await deletingOrchestrator(fixture) { _ in
                Issue.record("An active helper's home must not be moved")
                throw CocoaError(.fileWriteNoPermission)
            }
            await #expect(throws: AgentInboxService.Failure.self) { try await orchestrator.deleteAgent(fixture.agentID, trashHome: true) }
            #expect(try await fixture.service.agent(fixture.agentID).id == fixture.agentID)
        }

        @Test @MainActor
        func failedHomeDeletionKeepsConfirmationOpen() async throws {
            let db = try await Task.detached { try AppDatabaseManager(path: ":memory:").dbQueue }.value
            let fixture = try await Task.detached { try self.fixture(db: db, provider: AppAccount.key, calls: [:]) }.value
            defer { cleanUp(fixture) }
            let agent = fixture.agent
            let thread = try await fixture.service.botThread(agent.id)
            let connection = try await fixture.service.connection(threadID: thread)
            // A foreign home is rejected before the platform Trash is called.
            try FileManager.default.createDirectory(at: fixture.home, withIntermediateDirectories: true)
            try #"{"id":"another-agent"}"#.write(to: fixture.home.appending(path: "agent.json"), atomically: true, encoding: .utf8)
            let model = AgentsModel(service: fixture.service)
            model.pendingDeletion = agent
            await model.delete(agent, trashHome: true)
            #expect(model.pendingDeletion?.id == agent.id)
            #expect(model.error != nil && !model.isBusy)
            #expect(try await fixture.service.agent(agent.id).id == agent.id)
            #expect(await connection.isOpen)
            await model.delete(agent)
            #expect(model.pendingDeletion == nil && model.error == nil && !model.isBusy)
            #expect(FileManager.default.fileExists(atPath: fixture.home.path))
        }

        @Test func homeDeletionClosesCachedProcessesAndPreventsHomeRecreation() async throws {
            let db = try AppDatabaseManager(path: ":memory:").dbQueue
            let fixture = try fixture(db: db, provider: AppAccount.key, calls: [:])
            defer { cleanUp(fixture) }
            try fixture.inbox.setPaused(true)
            let thread = try await fixture.service.botThread(fixture.agentID)
            _ = try await fixture.service.connection(threadID: thread)
            #expect(await fixture.service.sessions[thread] != nil)
            let queued = ChatRunRecord(
                id: .v7(), threadID: thread, rootRunID: .v7(), status: "queued", input: "Continue", effort: "medium",
                approvalMethod: "ask", createdAt: .now
            )
            #expect(await fixture.service.unattendedRunEligible(queued, account: AppAccount.key))
            await fixture.service.setAgentHomeDeleting(fixture.agentID, deleting: true)
            #expect(await fixture.service.unattendedRunEligible(queued, account: AppAccount.key) == false)
            #expect(await fixture.service.sessions[thread] == nil)
            let moved = fixture.pi.rootURL.appending(path: "Moved")
            try FileManager.default.moveItem(at: fixture.home, to: moved)
            await #expect(throws: CancellationError.self) { _ = try await fixture.service.connection(threadID: thread) }
            await #expect(throws: CancellationError.self) { _ = try await fixture.service.botHome(fixture.agent) }
            #expect(!FileManager.default.fileExists(atPath: fixture.home.path))
            try FileManager.default.moveItem(at: moved, to: fixture.home)
            await fixture.service.setAgentHomeDeleting(fixture.agentID, deleting: false)
            #expect(await fixture.service.unattendedRunEligible(queued, account: AppAccount.key))
            _ = try await fixture.service.connection(threadID: thread)
            #expect(await fixture.service.sessions[thread] != nil)
            await fixture.service.closeSession(thread)
        }

        @Test(arguments: [false, true])
        func homeDeletionDrainsPendingWorkerStartup(scoped: Bool) async throws {
            let db = try AppDatabaseManager(path: ":memory:").dbQueue
            let transport = TestPiTransport(delaysStartup: true)
            let fixture = try fixture(db: db, provider: AppAccount.key, calls: [:], workerTransport: transport)
            defer { cleanUp(fixture) }
            try fixture.inbox.setPaused(true)
            try AgentDirectoryStore(database: db).updateSettings(fixture.agentID) { $0.workspaceScope = scoped ? .all : nil }
            _ = try await fixture.service.botThread(fixture.agentID)
            let worker = try await fixture.service.startThread(model: nil, effort: "medium").id
            try await db.write { db in
                try AgentTaskRecord(
                    id: UUID.v7().uuidString, agentID: fixture.agentID, title: "Work", instructions: "Work", threadID: worker,
                    status: "active", createdAt: .now, updatedAt: .now
                ).insert(db)
            }
            _ = try await fixture.service.botHome(fixture.agent)
            let starting = Task {
                try await fixture.service.beginTurn(threadID: worker, inputs: [.text("Continue")], model: nil, effort: "medium", approvalMethod: .ask)
            }
            defer { starting.cancel() }
            try #require(await pollUntil { await transport.commands.contains { $0["type"] == .string("get_state") } })
            let state = try #require(await transport.commands.first { $0["type"] == .string("get_state") })
            #expect(await fixture.service.sessions[worker] == nil)
            let orchestrator = await deletingOrchestrator(fixture) { home in
                let trash = fixture.pi.rootURL.appending(path: "Trash")
                try FileManager.default.moveItem(at: home, to: trash)
                return trash
            }
            try await orchestrator.deleteAgent(fixture.agentID, trashHome: true)
            #expect(await transport.isClosed)
            // Release the old implementation's pending response so a regression fails without hanging.
            if await !(transport.isClosed), let id = state["id"] { await transport.emit(TestPiTransport.response(id: id)) }
            await #expect(throws: (any Error).self) { _ = try await starting.value }
            #expect(await fixture.service.sessions[worker] == nil)
            #expect(await transport.commands.allSatisfy { $0["type"] != .string("prompt") })
            await fixture.service.closeSession(worker)
        }

        @Test(arguments: [false, true])
        func deletionDuringPreparationCannotConvertAWorkerIntoOrdinaryChat(scoped: Bool) async throws {
            let db = try AppDatabaseManager(path: ":memory:").dbQueue
            let fixture = try fixture(db: db, provider: AppAccount.key, calls: [:])
            defer { cleanUp(fixture) }
            try fixture.inbox.setPaused(true)
            try AgentDirectoryStore(database: db).updateSettings(fixture.agentID) { $0.workspaceScope = scoped ? .all : nil }
            _ = try await fixture.service.botThread(fixture.agentID)
            let worker = try await fixture.service.startThread(model: nil, effort: "medium").id
            try await db.write { db in
                try AgentTaskRecord(
                    id: UUID.v7().uuidString, agentID: fixture.agentID, title: "Work", instructions: "Work", threadID: worker,
                    status: "active", createdAt: .now, updatedAt: .now
                ).insert(db)
            }
            _ = try await fixture.service.botHome(fixture.agent)
            let previous = fixture.pi.contextStore.configuration
            func resume() { fixture.pi.contextStore.apply(providers: Array(previous.providers.values), directory: fixture.pi.service.directory) }
            fixture.pi.contextStore.beginActivation()
            defer { resume() }
            let starting = Task {
                try await fixture.service.beginTurn(threadID: worker, inputs: [.text("Continue")], model: nil, effort: "medium", approvalMethod: .ask)
            }
            defer { starting.cancel() }
            try #require(await pollUntil { await fixture.service.startingTurns[worker] != nil })
            #expect(await fixture.service.opening[worker] == nil)
            let orchestrator = await deletingOrchestrator(fixture) { home in
                let trash = fixture.pi.rootURL.appending(path: "Trash")
                try FileManager.default.moveItem(at: home, to: trash)
                return trash
            }
            let deletion = Task { try await orchestrator.deleteAgent(fixture.agentID, trashHome: true) }
            let deleted = await pollUntil { (try? AgentDirectoryStore(database: db).agent(fixture.agentID)) == nil }
            resume()
            try #require(deleted)
            try await deletion.value
            await #expect(throws: CancellationError.self) { _ = try await starting.value }
            #expect(try await db.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM chat_runs WHERE threadID=?", arguments: [worker]) } == 0)
            #expect(await fixture.service.sessions[worker] == nil)
            await fixture.service.closeSession(worker)
            let fresh = try await fixture.service.beginTurn(
                threadID: worker, inputs: [.text("New ordinary request")], model: nil, effort: "medium", approvalMethod: .ask
            )
            #expect(try ChatThreadStore(dbQueue: db).run(id: fresh.id)?.origin == "user")
            await fixture.service.closeSession(worker)
        }
    }
#endif
