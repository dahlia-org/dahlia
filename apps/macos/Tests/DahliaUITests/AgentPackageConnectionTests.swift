#if canImport(Testing)
    import DahliaFoundation
    import Foundation
    import Testing
    @testable import DahliaAI
    @testable import DahliaDomain

    struct AgentPackageConnectionTests {
        @Test(.timeLimit(.minutes(1)), arguments: [false, true])
        func nextTurnRefreshesConnectorSetupWithoutInterruptingTheRunningTurn(clear: Bool) async throws {
            let transports = TestPiTransportLog()
            let runtime = TestPiRuntime { options in
                if options.mode != .chat {
                    return TestPiTransport(reply: TestPiRuntime.modelsReply([TestPiTransport.model(provider: "openai", id: "gpt-test")]))
                }
                let transport = TestPiTransport()
                transports.append(transport)
                return transport
            }
            defer { try? FileManager.default.removeItem(at: runtime.rootURL) }
            let store = try await Task.detached { try ChatThreadStore(dbQueue: AppDatabaseManager(path: ":memory:").dbQueue) }.value
            let settings = AgentMCPSettings(servers: ["first", "second"].map {
                AgentMCPServer(id: .v7(), name: $0, providerID: nil, service: $0, direct: .init(command: "not-executed"))
            })
            let first = try #require(settings.connectionID(for: "first"))
            let second = try #require(settings.connectionID(for: "second"))
            let service = ChatSessionEngine(
                runtime: runtime.service, historyStore: store,
                agentLocator: PiAgentDirectoryLocator(applicationSupportURL: runtime.rootURL),
                mcpExecutableURL: URL(filePath: "/usr/bin/true"), mcpSettings: { settings }
            )
            let package = try #require(try AgentPackage.bundled().first { $0.definition.id == "supervisor" })
            let agent = try await service.orchestrator.createAgent(
                name: "Connections", avatar: package.definition.identity.avatar, color: package.definition.identity.color,
                soul: package.soul, package: package, connectorBindings: ["mail": first], activate: false
            )
            let thread = try await service.botThread(agent.id)
            let lease = await service.acquireThreadLease(threadID: thread)
            let original = try await service.connection(threadID: thread)
            #expect(try await service.connection(threadID: thread) === original)
            let turn: ChatTurnHandle
            do {
                turn = try await service.beginTurn(
                    threadID: thread, inputs: [.text("Wait for this turn")], model: "openai/gpt-test", effort: "medium", approvalMethod: .ask
                )
            } catch let running as ChatAutomaticTurnInProgress {
                turn = running.handle
            }
            try await service.orchestrator.bindPackageConnector(agent.id, key: "mail", connection: clear ? nil : second, expected: first)
            #expect(try await service.connection(threadID: thread) === original)
            let transport = try #require(transports.all.first)
            #expect(await !transport.isClosed)
            await transport.emit(TestPiTransport.assistantEnd("Done"))
            await transport.emit(TestPiTransport.settled())
            for try await _ in turn.events {}
            let refreshed = try await service.connection(threadID: thread)
            #expect(refreshed !== original)
            #expect(await transport.isClosed)
            let launch = try #require(runtime.launches.all.last { $0.mode == .chat })
            let prompt = launch.arguments.indices.filter { launch.arguments[$0] == "--append-system-prompt" }
                .map { runtime.launches.promptText(for: launch.arguments[$0 + 1]) }.joined(separator: "\n")
            #expect(prompt.contains(clear ? "\"registered_server\":null" : "\"registered_server\":\"second\""))
            #expect(!prompt.contains("\"registered_server\":\"first\""))
            await service.releaseThreadLease(threadID: thread, leaseID: lease)
            await service.closeSession(thread)
        }
    }
#endif
