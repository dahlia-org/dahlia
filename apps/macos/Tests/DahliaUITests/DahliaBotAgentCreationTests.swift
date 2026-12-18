import DahliaStorage
import DahliaUI
@testable import DahliaAI
@testable import DahliaDomain
#if canImport(Testing)
    import DahliaFoundation
    import Foundation
    import GRDB
    import Testing

    extension AlwaysOnRuntimeTests.DahliaBotRuntimeTests {
        @Test func changingOneAgentModelPreservesTheOtherChoice() async throws {
            let db = try AppDatabaseManager(path: ":memory:").dbQueue
            let fixture = try fixture(db: db, provider: AppAccount.key, calls: [:])
            defer { cleanUp(fixture) }
            try await fixture.service.orchestrator.setAgentModel(fixture.agentID, use: .unattended, model: "notice", effort: "high")
            try await fixture.service.orchestrator.setAgentModel(fixture.agentID, use: .intake, model: "intake", effort: "low")
            var agent = try await fixture.service.agent(fixture.agentID)
            #expect(agent.settings.intakeModel == "intake" && agent.settings.intakeEffort == "low")
            #expect(agent.settings.unattendedModel == "notice" && agent.settings.unattendedEffort == "high")
            try await fixture.service.orchestrator.setAgentModel(fixture.agentID, use: .unattended, model: "", effort: "")
            agent = try await fixture.service.agent(fixture.agentID)
            #expect(agent.settings.unattendedModel == nil && agent.settings.unattendedEffort == nil)
            #expect(agent.settings.intakeModel == "intake" && agent.settings.intakeEffort == "low")
        }

        @Test func manualTaskCannotLaunchOrSendOutsideItsAgent() async throws {
            let db = try AppDatabaseManager(path: ":memory:").dbQueue
            let store = ChatThreadStore(dbQueue: db)
            let target = UUID.v7().uuidString
            try store.createThread(ChatThreadRecord(id: target, accountID: AppAccount.key, title: "Ordinary", createdAt: .now, updatedAt: .now))
            let replies = CommandLog()
            let fixture = try fixture(db: db, provider: AppAccount.key, calls: [.interactive: [
                threadCall("thread_launch", ["title": .string("Launch"), "message": .string("Work")]),
                threadCall("thread_launch", ["title": .string("Idle")]),
                threadCall("thread_send", ["thread_id": .string(target), "message": .string("Work"), "client_request_id": .string("send")]),
            ]], replies: replies, holdsLaunched: false)
            defer { cleanUp(fixture) }
            try AgentDirectoryStore(database: db).updateSettings(fixture.agentID) { $0.workspaceScope = .all }
            let task = try await fixture.service.startThread(model: nil, effort: "medium").id
            try fixture.inbox.openTask(threadID: task, title: "Task", instructions: "Work", eventIDs: [])
            let handle = try await fixture.service.beginTurn(
                threadID: task, inputs: [.text("Continue")], model: nil, effort: "medium", approvalMethod: .ask
            )
            for try await _ in handle.events {}
            #expect(answers(replies).count { $0.objectValue?["error"]?.stringValue == L10n.agentWorkerScope } == 3)
            #expect(try store.latestRun(threadID: target) == nil)
            #expect(try await db.read { try ChatThreadRecord.fetchCount($0) } == 2)
        }

        @Test func scopedWorkersKeepTheirOwnerUntilIdleAndReopenAsOrdinaryChats() async throws {
            let db = try AppDatabaseManager(path: ":memory:").dbQueue
            let fixture = try fixture(db: db, provider: AppAccount.key, calls: [:])
            defer { cleanUp(fixture) }
            let directory = AgentDirectoryStore(database: db)
            try directory.updateSettings(fixture.agentID) { $0.workspaceScope = .all }
            let requester = try await fixture.service.botThread(fixture.agentID)
            let store = ChatThreadStore(dbQueue: db)
            let thread = try await fixture.service.startThread(model: nil, effort: "medium").id
            let child = try await fixture.service.startThread(model: nil, effort: "medium").id
            func run(_ target: String) -> ChatRunRecord {
                ChatRunRecord(
                    id: .v7(), threadID: target, requestedByThreadID: requester, rootRunID: .v7(),
                    status: "queued", input: "Review", effort: "medium", approvalMethod: "ask", createdAt: .now
                )
            }
            #expect(throws: (any Error).self) { try store.enqueueWorkerRun(run(thread), requesterID: requester) }
            let queued = try store.enqueueWorkerRun(
                run(thread), requesterID: requester, handoff: .open(agentID: fixture.agentID, title: "Review", instructions: "", eventIDs: [])
            )
            _ = try await fixture.service.connection(threadID: thread)
            let marker = fixture.pi.rootURL.appending(path: "work/Workspaces/__all__/.dahlia-workspace-id")
            try UUID().uuidString.write(to: marker, atomically: true, encoding: .utf8)
            await #expect(throws: AgentInboxService.Failure.self) { _ = try await fixture.service.connection(threadID: thread) }
            try "__all__".write(to: marker, atomically: true, encoding: .utf8)
            let scoped = try await fixture.service.connection(threadID: thread)
            let worker = try #require(await fixture.service.sessions[thread]?.scopedWorker)
            #expect(worker.scope == .all && worker.agentID == fixture.agentID)
            try store.setParent(child, parentID: thread, accountID: AppAccount.key)
            for status in ["queued", "running", "waitingForUser"] {
                try store.setRunStatus(queued.id, status: status)
                await #expect(throws: AgentInboxService.Failure.self) { try await fixture.service.orchestrator.deleteAgent(fixture.agentID) }
            }
            try store.setRunStatus(queued.id, status: "completed")
            var request = run(child)
            request.requestedByThreadID = thread
            let nested = try store.enqueueWorkerRun(request, requesterID: thread)
            await #expect(throws: AgentInboxService.Failure.self) { try await fixture.service.orchestrator.deleteAgent(fixture.agentID) }
            try store.setRunStatus(nested.id, status: "completed")
            let pending = try store.undeliveredRuns(requesterID: thread)
            #expect(pending.map(\.id) == [nested.id])
            try await fixture.service.orchestrator.deleteAgent(fixture.agentID)
            #expect(try store.run(id: nested.id)?.suppressAutomaticNotification == true)
            var notification = run(thread)
            notification.requestedByThreadID = nil
            try store.enqueueNotification(notification, deliveredRuns: pending)
            #expect(try store.run(id: notification.id) == nil)
            #expect(throws: (any Error).self) { try store.enqueueWorkerRun(run(thread), requesterID: requester) }
            for target in [thread, child] {
                let id = UUID.v7()
                let manual = ChatRunRecord(
                    id: id, threadID: target, rootRunID: id, status: "running", input: "Review",
                    effort: "medium", approvalMethod: "ask", createdAt: .now
                )
                #expect(throws: CancellationError.self) {
                    try store.beginUserRun(manual, worker: worker, message: ChatHistoryCodec.user([.text("Review")]))
                }
                #expect(try store.run(id: id) == nil)
            }
            let ordinary = try await fixture.service.connection(threadID: thread)
            #expect(ordinary !== scoped)
            #expect(await fixture.service.sessions[thread]?.scopedWorker == nil)
        }

        @Test(arguments: ["directory", "database", "source"])
        func failedAgentCreationLeavesNoRowOrPartialHome(failure: String) async throws {
            let db = try AppDatabaseManager(path: ":memory:").dbQueue
            let fixture = try fixture(db: db, provider: AppAccount.key, calls: [:])
            defer { cleanUp(fixture) }
            let agentsURL = PiAgentDirectoryLocator(applicationSupportURL: fixture.pi.rootURL).agentsURL
            if failure == "directory" {
                try FileManager.default.createDirectory(at: agentsURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                try "BLOCKED".write(to: agentsURL, atomically: true, encoding: .utf8)
            } else if failure == "database" {
                try await db
                    .write {
                        try $0
                            .execute(sql: "CREATE TRIGGER fail_new_agent BEFORE INSERT ON agents BEGIN SELECT RAISE(ABORT, 'test failure'); END")
                    }
            }
            await #expect(throws: (any Error).self) {
                _ = try await fixture.service.orchestrator.createAgent(
                    name: "Retry", avatar: "mascot:E1", color: "#b3dbf4", soul: "Guidance",
                    sources: failure == "source" ? [.beforeMeetings(hours: 24), .meetings(start: false, end: false)] : []
                )
            }
            #expect(try await db.read { try AgentRecord.fetchCount($0) } == 1)
            #expect(!FileManager.default.fileExists(atPath: agentsURL.appending(path: "retry").path))
            if failure == "directory" {
                #expect(try String(contentsOf: agentsURL, encoding: .utf8) == "BLOCKED")
                try FileManager.default.removeItem(at: agentsURL)
            } else if failure == "database" {
                try await db.write { try $0.execute(sql: "DROP TRIGGER fail_new_agent") }
            }
            let made = try await fixture.service.orchestrator.createAgent(name: "Retry", avatar: "mascot:E1", color: "#b3dbf4", soul: "Guidance")
            #expect(made.directory == "retry")
            #expect(try await db.read { try AgentRecord.fetchCount($0) } == 2)
            #expect(AgentHome.soulFile(agentsURL.appending(path: made.directory)) == "Guidance")
        }

        @Test func aCandidateCreatedAfterInventoryIsPreservedOnFailure() async throws {
            let db = try AppDatabaseManager(path: ":memory:").dbQueue
            let fixture = try fixture(db: db, provider: AppAccount.key, calls: [:])
            defer { cleanUp(fixture) }
            let locator = PiAgentDirectoryLocator(applicationSupportURL: fixture.pi.rootURL)
            let service = ChatSessionEngine(
                runtime: fixture.pi.service, historyStore: ChatThreadStore(dbQueue: db), agentLocator: locator,
                initializeAgentHome: { home, agent, soul in
                    // The inventory missed this entry, as with a concurrent creator.
                    try "FOREIGN".write(to: home, atomically: true, encoding: .utf8)
                    try AgentHome.create(home, agent: agent, instructions: "rules", soul: soul)
                }
            )
            await #expect(throws: POSIXError.self) {
                _ = try await service.orchestrator.createAgent(name: "Race", avatar: "mascot:E1", color: "#b3dbf4", soul: "Guidance")
            }
            #expect(try String(contentsOf: locator.agentHomeURL("race"), encoding: .utf8) == "FOREIGN")
            #expect(try await db.read { try AgentRecord.fetchCount($0) } == 1)
        }

        @Test func preparingAnAgentHomeDoesNotHoldTheSharedDatabaseWriter() async throws {
            let db = try AppDatabaseManager(path: ":memory:").dbQueue
            let fixture = try fixture(db: db, provider: AppAccount.key, calls: [:])
            defer { cleanUp(fixture) }
            let gate = HomePreparationGate()
            let locator = PiAgentDirectoryLocator(applicationSupportURL: fixture.pi.rootURL)
            let service = ChatSessionEngine(
                runtime: fixture.pi.service, historyStore: ChatThreadStore(dbQueue: db), agentLocator: locator,
                initializeAgentHome: { home, agent, soul in
                    await gate.wait()
                    try AgentHome.create(home, agent: agent, instructions: "rules", soul: soul)
                }
            )
            let creating = Task {
                try await service.orchestrator.createAgent(name: "Prepared", avatar: "mascot:E1", color: "#b3dbf4", soul: "Guidance")
            }
            #expect(await pollUntil { await gate.isPending })
            let writing = Task {
                let count = try await db.write { db in
                    try ChatThreadRecord(
                        id: UUID.v7().uuidString, accountID: AppAccount.key, title: "Durable write", createdAt: .now, updatedAt: .now
                    ).insert(db)
                    return try AgentRecord.fetchCount(db)
                }
                await gate.didWrite()
                return count
            }
            let writerWasFree = await pollUntil { await gate.writeCompleted }
            await gate.release()
            _ = try await creating.value
            let countBeforePublication = try await writing.value
            #expect(writerWasFree)
            #expect(countBeforePublication == 1)
            #expect(AgentHome.soulFile(locator.agentHomeURL("prepared")) == "Guidance")
        }

        private actor HomePreparationGate {
            private var continuation: CheckedContinuation<Void, Never>?
            private var released = false
            var isPending: Bool { continuation != nil }
            private(set) var writeCompleted = false
            func wait() async {
                guard !released else { return }
                await withCheckedContinuation { continuation = $0 }
            }

            func release() {
                released = true
                continuation?.resume()
                continuation = nil
            }

            func didWrite() { writeCompleted = true }
        }

    }
#endif
