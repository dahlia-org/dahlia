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
