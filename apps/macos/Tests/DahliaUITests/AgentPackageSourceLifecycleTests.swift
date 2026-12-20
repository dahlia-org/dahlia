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
            package.definition.automation.sources = ["incoming", "shared"].map {
                .init(id: $0, name: $0, kind: "mcp", connector: "mail", instructions: "Read requests", intervalMinutes: 15, options: .init())
            }
            let agent = try await service.orchestrator.createAgent(
                name: "Lifecycle", avatar: package.definition.identity.avatar, color: package.definition.identity.color,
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
                var editable = try #require(try inbox.sources().first { $0.id == original.id })
                #expect(!editable.enabled)
                editable.instructions = "Edited while inactive"
                do { try inbox.saveSource(editable) } catch { Issue.record("Inactive condition edit failed: \(error)") }
                try await database.dbQueue.write { db in
                    try db.execute(sql: "UPDATE agent_event_sources SET enabled=1 WHERE id=?", arguments: [original.id])
                }
                let persisted = try await database.dbQueue.read { db in try AgentSourceRecord.fetchOne(db, key: original.id) }
                let inconsistent = try #require(persisted)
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
            #expect(try await service.exportAgentPackage(agent.id).definition.automation.sources.count == 2)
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
            #expect(try await service.agent(agent.id).settings.definition?.automation.sources.contains { $0.id == "incoming" } == true)
            try AgentInboxService(dbQueue: database.dbQueue).deleteSource(id: latest.id)
            let afterDeletion = try await service.agent(agent.id)
            #expect(afterDeletion.settings.packageSourceIDs["incoming"] == nil)
            #expect(afterDeletion.settings.definition?.automation.sources.contains { $0.id == "incoming" } == false)
            try await service.orchestrator.bindPackageConnector(agent.id, key: "mail", connection: nil, expected: first)
            let cleared = try await service.exportAgentPackage(agent.id)
            #expect(cleared.definition.automation.sources.count == 2)
            #expect(!cleared.definition.automation.sources.contains { $0.id == "incoming" })
            try await service.orchestrator.bindPackageConnector(agent.id, key: "mail", connection: second, expected: nil)
            let rebound = try await service.exportAgentPackage(agent.id)
            #expect(rebound.definition.automation.sources.count == 2)
            #expect(!rebound.definition.automation.sources.contains { $0.id == "incoming" })
            let archive = runtime.rootURL.appending(path: "after-deletion.tar.gz")
            try await service.writeAgentPackage(rebound, to: archive)
            #expect(try await service.readAgentPackage(archive).definition.automation.sources == rebound.definition.automation.sources)
            #expect(throws: (any Error).self) { try inbox.saveSource(latest) }
        }

        @Test(arguments: ["calendar", "meeting"])
        func nativeSourcesRejectNewMCPReferencesAndIgnoreLegacyBindingMetadata(kind: String) async throws {
            let runtime = TestPiRuntime { _ in TestPiTransport() }
            defer { try? FileManager.default.removeItem(at: runtime.rootURL) }
            let database = try await Task.detached { try AppDatabaseManager(path: ":memory:") }.value
            let settings = AgentMCPSettings(servers: [
                AgentMCPServer(id: .v7(), name: "mail", providerID: nil, service: "mail", direct: .init(command: "not-executed")),
            ])
            let connection = try #require(settings.connectionID(for: "mail"))
            let service = ChatSessionEngine(
                runtime: runtime.service, historyStore: ChatThreadStore(dbQueue: database.dbQueue),
                agentLocator: PiAgentDirectoryLocator(applicationSupportURL: runtime.rootURL), mcpSettings: { settings }
            )
            var package = try #require(try AgentPackage.bundled().first { $0.definition.id == "supervisor" })
            var options = AgentSourceOptions()
            options.meetingEnded = true
            package.definition.automation.sources = [.init(
                id: "native", name: "Native", kind: kind, connector: "mail", instructions: "Native signals", intervalMinutes: 15,
                dailyAt: kind == "calendar" ? "08:00" : nil, options: options
            )]
            #expect(throws: (any Error).self) { try package.validate() }
            package.definition.automation.sources[0].connector = nil
            let agent = try await service.orchestrator.createAgent(
                name: "Native", avatar: package.definition.identity.avatar, color: package.definition.identity.color,
                soul: package.soul, package: package, activate: true
            )
            let inbox = AgentInboxService(dbQueue: database.dbQueue, agentID: agent.id)
            let source = try #require(try inbox.sources().first)
            try await service.orchestrator.changeAgentSettings(agent.id) { settings in
                settings.definition?.automation.sources[0].connector = "mail"
                settings.retiredPackageSourceIDs = [source.id]
            }
            #expect(try inbox.source(source.id)?.enabled == true)
            do { try inbox.saveSource(source) } catch { Issue.record("Native condition edit failed: \(error)") }
            try await service.orchestrator.bindPackageConnector(agent.id, key: "mail", connection: connection, expected: nil)
            #expect(try inbox.sources().count == 1)
            #expect(try inbox.source(source.id)?.enabled == true)
            try await service.orchestrator.bindPackageConnector(agent.id, key: "mail", connection: nil, expected: connection)
            let exported = try await service.exportAgentPackage(agent.id)
            #expect(exported.definition.automation.sources.count == 1)
            #expect(exported.definition.automation.sources.first?.kind == kind)
            #expect(exported.definition.automation.sources.first?.connector == nil)
        }
    }
#endif
