#if canImport(Testing)
    import DahliaFoundation
    import DahliaStorage
    import Foundation
    import GRDB
    import Testing
    @testable import DahliaAI
    @testable import DahliaDomain

    struct AgentPackageSourceLifecycleTests {
        @Test(arguments: [false, true])
        func replacedAndUnboundSourcesStayInactiveAcrossEditsAndIntake(clear: Bool) async throws {
            let runtime = TestPiRuntime { _ in TestPiTransport() }
            defer { try? FileManager.default.removeItem(at: runtime.rootURL) }
            let database = try await Task.detached { try AppDatabaseManager(path: ":memory:") }.value
            let store = ChatThreadStore(dbQueue: database.dbQueue)
            let settings = AgentMCPSettings(servers: ["first", "second"].map {
                AgentMCPServer(id: .v7(), name: $0, providerID: nil, service: $0, direct: .init(command: "not-executed"))
            })
            let first = try #require(settings.connectionID(for: "first"))
            let second = try #require(settings.connectionID(for: "second"))
            let service = ChatSessionEngine(
                runtime: runtime.service, historyStore: store,
                agentLocator: PiAgentDirectoryLocator(applicationSupportURL: runtime.rootURL), mcpSettings: { settings }
            )
            var package = try #require(try AgentPackage.bundled().first { $0.definition.id == "supervisor" })
            package.definition.sources = ["incoming", "shared"].map {
                .init(id: $0, name: $0, kind: "mcp", connector: "mail", instructions: "Read requests", intervalMinutes: 15, options: .init())
            }
            let agent = try await service.orchestrator.createAgent(
                name: "Lifecycle", avatar: package.definition.avatar, color: package.definition.color,
                soul: package.soul, package: package, connectorBindings: ["mail": first], activate: true
            )
            let inbox = AgentInboxService(dbQueue: database.dbQueue, agentID: agent.id)
            let originals = try inbox.sources()
            let old = try #require(originals.first)
            try inbox.record([.init(key: "saved", note: "Keep history")], caller: .intake(sourceID: old.id))
            let historyThread = try await service.orchestrator.intakeThread(sourceID: old.id)
            try await service.orchestrator.bindPackageConnector(agent.id, key: "mail", connection: clear ? nil : second, expected: first)
            for original in originals {
                var stale = original
                stale.enabled = true
                #expect(throws: (any Error).self) { try inbox.saveSource(stale) }
                // Simulate an already-persisted enabled row, then use its current revision to test every intake boundary.
                try await database.dbQueue.write { db in
                    try db.execute(sql: "UPDATE agent_event_sources SET enabled=1 WHERE id=?", arguments: [original.id])
                }
                let inconsistent = try #require(try inbox.sources().first { $0.id == original.id })
                #expect(try !inbox.dueSources().contains { $0.id == original.id })
                #expect(try inbox.source(original.id)?.enabled == false)
                await #expect(throws: CancellationError.self) { try await service.orchestrator.validateBotActivity(source: inconsistent) }
                #expect(throws: (any Error).self) {
                    try inbox.record(
                        [.init(key: "late", note: "Must not publish")],
                        caller: .intake(sourceID: original.id, revision: inconsistent.revision)
                    )
                }
                #expect(throws: (any Error).self) { try inbox.intakeLowerBound(sourceID: original.id, revision: inconsistent.revision, now: .now) }
                #expect(throws: (any Error).self) { try inbox.commitIntake(sourceID: original.id, revision: inconsistent.revision, cursor: "late") }
                #expect(try inbox.sources().first { $0.id == original.id }?.cursor == nil)
            }
            #expect(try inbox.sources().count == (clear ? 2 : 4))
            #expect(try inbox.recentEvents().count == 1)
            #expect(try await service.orchestrator.intakeThread(sourceID: old.id) == historyThread)
            #expect(try await service.exportAgentPackage(agent.id).definition.sources.count == 2)
            try await service.orchestrator.bindPackageConnector(agent.id, key: "mail", connection: first, expected: clear ? nil : second)
            let latestID = try #require(try await service.agent(agent.id).settings.packageSourceIDs["incoming"])
            var latest = try #require(try inbox.source(latestID))
            #expect(latest.id != old.id && !latest.enabled && latest.cursor == nil)
            latest.enabled = true
            try inbox.saveSource(latest)
            #expect(try inbox.dueSources().contains { $0.id == latest.id })
            var manual = latest
            manual.id = UUID.v7().uuidString
            manual.name = "Manual"
            try inbox.saveSource(manual)
            #expect(try inbox.dueSources().contains { $0.id == manual.id })
            try inbox.deleteSource(id: old.id)
            #expect(try inbox.source(old.id) == nil)
            #expect(try inbox.source(latest.id) != nil)
            var resurrected = old
            resurrected.enabled = true
            #expect(throws: (any Error).self) { try inbox.saveSource(resurrected) }
        }
    }
#endif
