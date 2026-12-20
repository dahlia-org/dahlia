#if canImport(Testing)
    import DahliaFoundation
    import Foundation
    import Testing
    @testable import DahliaAI
    @testable import DahliaDomain
    @testable import DahliaUI

    @MainActor
    struct AgentPackageInstallationTests {
        @Test(arguments: [false, true])
        func sizeLimitCreatesCompleteHomesOrRejectsActualOversizeBeforePublication(longerName: Bool) async throws {
            let runtime = TestPiRuntime { _ in TestPiTransport() }
            defer { try? FileManager.default.removeItem(at: runtime.rootURL) }
            let store = try await Task.detached { try ChatThreadStore(dbQueue: AppDatabaseManager(path: ":memory:").dbQueue) }.value
            let locator = PiAgentDirectoryLocator(applicationSupportURL: runtime.rootURL)
            let service = ChatSessionEngine(runtime: runtime.service, historyStore: store, agentLocator: locator)
            var package = try #require(try AgentPackage.bundled().first { $0.definition.id == "supervisor" })
            package.definition.tools.allowed = nil
            package.definition.identity.summary.en = ""
            let overhead = try package.encodedDefinition().count
            package.definition.identity.summary.en = String(repeating: "x", count: 262_144 - overhead)
            #expect(try package.encodedDefinition().count == 262_144)
            try package.validate()
            let name = package.definition.identity.name + (longerName ? " extended" : "")
            if longerName {
                await #expect(throws: (any Error).self) {
                    _ = try await service.orchestrator.createAgent(
                        name: name, avatar: package.definition.identity.avatar, color: package.definition.identity.color,
                        soul: package.soul, package: package, activate: false
                    )
                }
                #expect(try store.agents.orderedAgents().isEmpty)
                #expect(try FileManager.default.contentsOfDirectory(atPath: locator.agentsURL.path).isEmpty)
            } else {
                let agent = try await service.orchestrator.createAgent(
                    name: name, avatar: package.definition.identity.avatar, color: package.definition.identity.color,
                    soul: package.soul, package: package, activate: false
                )
                let home = locator.agentHomeURL(agent.directory)
                let data = try Data(contentsOf: home.appending(path: "agent.json"))
                #expect(data.count <= 262_144)
                #expect(try JSONDecoder().decode(AgentDefinition.self, from: data) == agent.portableDefinition)
                #expect(try AgentHome.deletionURL(agent: agent, locator: locator) == home)
            }
        }

        @Test func connectionBindingCreatesPausedSourcesAndKeepsPreviousRows() async throws {
            let runtime = TestPiRuntime { _ in TestPiTransport() }
            defer { try? FileManager.default.removeItem(at: runtime.rootURL) }
            let store = try await Task.detached { try ChatThreadStore(dbQueue: AppDatabaseManager(path: ":memory:").dbQueue) }.value
            let servers = ["first", "second"].map {
                AgentMCPServer(
                    id: .v7(),
                    name: $0,
                    providerID: nil,
                    service: $0,
                    direct: .init(command: "not-executed")
                )
            }
            let settings = AgentMCPSettings(servers: servers)
            let first = try #require(settings.connectionID(for: "first"))
            let second = try #require(settings.connectionID(for: "second"))
            let service = ChatSessionEngine(
                runtime: runtime.service,
                historyStore: store,
                agentLocator: PiAgentDirectoryLocator(applicationSupportURL: runtime.rootURL),
                mcpSettings: { settings }
            )
            var package = try #require(try AgentPackage.bundled().first { $0.definition.id == "supervisor" })
            package.definition.connectors = [.init(
                id: "messages",
                name: "Messages",
                kind: .mcp,
                required: false,
                purpose: .init(en: "Read requests")
            )]
            package.definition.automation.sources = [.init(
                id: "incoming",
                name: "Incoming",
                kind: "mcp",
                connector: "messages",
                instructions: "Read requests",
                intervalMinutes: 15,
                options: .init()
            )]
            let agent = try await service.orchestrator.createAgent(
                name: package.definition.identity.name,
                avatar: package.definition.identity.avatar,
                color: package.definition.identity.color,
                soul: package.soul,
                package: package,
                activate: false
            )
            #expect(try await service.orchestrator.loadAlwaysOnSettings(agent.id).sources.isEmpty)
            let pending = try await service.exportAgentPackage(agent.id)
            #expect(pending.definition.connectors == package.definition.connectors)
            #expect(pending.definition.automation.sources == package.definition.automation.sources)
            try await service.orchestrator.bindPackageConnector(agent.id, key: "messages", connection: first, expected: nil)
            let bound = try await service.orchestrator.loadAlwaysOnSettings(agent.id)
            #expect(bound.sources.count == 1 && bound.sources[0].connectionID == first && !bound.sources[0].enabled)
            let boundSnapshot = try await service.exportAgentPackage(agent.id)
            #expect(boundSnapshot.definition.connectors == package.definition.connectors)
            #expect(boundSnapshot.definition.automation.sources.first?.id == "incoming")
            #expect(boundSnapshot.definition.automation.sources.first?.connector == "messages")
            let inbox = try await service.orchestrator.inboxService(agent.id)
            var edited = bound.sources[0]
            edited.instructions = "Keep my custom filter"
            edited.allowedSenders = #"["allowed@example.com"]"#
            try inbox.saveSource(edited)
            await #expect(throws: (any Error).self) {
                try await service.orchestrator.bindPackageConnector(agent.id, key: "messages", connection: second, expected: nil)
            }
            try await service.orchestrator.bindPackageConnector(agent.id, key: "messages", connection: second, expected: first)
            let rebound = try await service.orchestrator.loadAlwaysOnSettings(agent.id)
            #expect(rebound.sources.count == 2 && rebound.sources.allSatisfy { !$0.enabled })
            #expect(rebound.sources.contains { $0.id == bound.sources[0].id && $0.connectionID == first })
            #expect(rebound.sources.first { $0.connectionID == second }?.instructions == "Keep my custom filter")
            let snapshot = try await service.exportAgentPackage(agent.id)
            let serialized = try String(decoding: JSONEncoder().encode(snapshot.definition), as: UTF8.self)
            #expect(!serialized.contains(first) && !serialized.contains(second))
            #expect(snapshot.definition.automation.sources.count == 1)
            #expect(snapshot.definition.connectors == package.definition.connectors)
            #expect(rebound.sources.first { $0.connectionID == second }?.allowedSenders == edited.allowedSenders)
            #expect(!serialized.contains("allowed@example.com"))
            try await service.orchestrator.bindPackageConnector(agent.id, key: "messages", connection: nil, expected: second)
            let cleared = try await service.exportAgentPackage(agent.id)
            #expect(cleared.definition.automation.sources.count == 1)
            #expect(cleared.definition.automation.sources.first?.instructions == edited.instructions)
            try await service.orchestrator.bindPackageConnector(agent.id, key: "messages", connection: first, expected: nil)
            let restored = try await service.orchestrator.loadAlwaysOnSettings(agent.id)
            let currentID = try #require(try await service.agent(agent.id).settings.packageSourceIDs["incoming"])
            #expect(restored.sources.first { $0.id == currentID }?.allowedSenders == edited.allowedSenders)
            #expect(try await service.exportAgentPackage(agent.id).definition.automation.sources.count == 1)
            try await service.orchestrator.bindPackageConnector(agent.id, key: "messages", connection: second, expected: first)
            #expect(snapshot.definition.connectors.first { $0.id == "messages" } == package.definition.connectors.first)
            #expect(snapshot.definition.automation.sources.first { $0.id == "incoming" }?.connector == "messages")
            let saved = try await service.agent(agent.id)
            #expect(saved.settings.workerApprovalMethod == agent.settings.workerApprovalMethod)
            let setup = try #require(try await service.packageConnectionContext(saved, settings: settings))
            let value = try JSONDecoder().decode(JSONValue.self, from: Data(setup.utf8))
            #expect(value.objectValue?["expected_connections"]?.arrayValue?.first?.objectValue?["registered_server"] == .string("second"))
            var manual = edited
            manual.id = UUID.v7().uuidString
            manual.name = "Manual source"
            try inbox.saveSource(manual)
            let withManual = try await service.exportAgentPackage(agent.id)
            #expect(withManual.definition.automation.sources.count == 2)
            #expect(withManual.definition.automation.sources.contains { $0.name == manual.name })
            #expect(withManual.definition.connectors.count == 2)
        }

        @Test func emptyDefinitionAndSupportingFilesRoundTripThroughDirectoryAndAgentExport() async throws {
            let runtime = TestPiRuntime { _ in TestPiTransport() }
            defer { try? FileManager.default.removeItem(at: runtime.rootURL) }
            let store = try await Task.detached { try ChatThreadStore(dbQueue: AppDatabaseManager(path: ":memory:").dbQueue) }.value
            let service = ChatSessionEngine(
                runtime: runtime.service, historyStore: store,
                agentLocator: PiAgentDirectoryLocator(applicationSupportURL: runtime.rootURL)
            )
            var package = try #require(try AgentPackage.bundled().first { $0.definition.id == "supervisor" })
            package.files["SOUL.md"] = Data()
            package.files["views/empty.txt"] = Data()
            package.definition.views = [.init(name: .init(en: "Report", ja: "レポート"), path: "work/report.md")]
            let folder = runtime.rootURL.appending(path: "package")
            try FileManager.default.createDirectory(at: folder.appending(path: "views"), withIntermediateDirectories: true)
            try JSONEncoder().encode(package.definition).write(to: folder.appending(path: "agent.json"))
            for (path, data) in package.files {
                try data.write(to: folder.appending(path: path))
            }
            let imported = try await service.readAgentPackage(folder)
            #expect(imported == package)
            let agent = try await service.orchestrator.createAgent(
                name: "Blank", avatar: package.definition.identity.avatar, color: package.definition.identity.color,
                soul: "", package: imported, activate: false
            )
            let exported = try await service.exportAgentPackage(agent.id)
            let home = try await service.botHome(agent)
            let homeDefinition = try JSONDecoder().decode(AgentDefinition.self, from: Data(contentsOf: home.appending(path: "agent.json")))
            #expect(homeDefinition.id == imported.definition.id)
            #expect(homeDefinition.identity.name == "Blank")
            #expect(homeDefinition.views == imported.definition.views)
            #expect(exported.definition.views == imported.definition.views)
            #expect(exported.files["SOUL.md"] == Data())
            #expect(exported.files["views/empty.txt"] == Data())
            let archive = runtime.rootURL.appending(path: "empty.tar.gz")
            try await service.writeAgentPackage(exported, to: archive)
            #expect(try await service.readAgentPackage(archive) == exported)
        }

        @Test(arguments: [false, true])
        func exportKeepsConnectorRequirementsWithoutRowsAndForSharedUnboundRoles(withSuggestions: Bool) async throws {
            let runtime = TestPiRuntime { _ in TestPiTransport() }
            defer { try? FileManager.default.removeItem(at: runtime.rootURL) }
            let store = try await Task.detached { try ChatThreadStore(dbQueue: AppDatabaseManager(path: ":memory:").dbQueue) }.value
            let service = ChatSessionEngine(
                runtime: runtime.service, historyStore: store,
                agentLocator: PiAgentDirectoryLocator(applicationSupportURL: runtime.rootURL), mcpSettings: { .init() }
            )
            var package = try #require(try AgentPackage.bundled().first { $0.definition.id == "supervisor" })
            if withSuggestions {
                package.definition.automation.sources = ["first", "second"].map {
                    .init(id: $0, name: $0, kind: "mcp", connector: "mail", instructions: "Read requests", intervalMinutes: 15, options: .init())
                }
            }
            let agent = try await service.orchestrator.createAgent(
                name: package.definition.identity.name, avatar: package.definition.identity.avatar, color: package.definition.identity.color,
                soul: package.soul, package: package, activate: false
            )
            let snapshot = try await service.exportAgentPackage(agent.id)
            #expect(snapshot.definition.connectors == package.definition.connectors)
            #expect(snapshot.definition.automation.sources == package.definition.automation.sources)
            let file = runtime.rootURL.appending(path: "shared.tar.gz")
            try await service.writeAgentPackage(snapshot, to: file)
            #expect(try await service.readAgentPackage(file) == snapshot)
        }

        @Test func importedAccountsHaveIndependentHomesAndPausedJobsAndExportOnlyDefinitions() async throws {
            let runtime = TestPiRuntime { _ in TestPiTransport() }
            defer { try? FileManager.default.removeItem(at: runtime.rootURL) }
            let workspace = WorkspaceRecord(id: .v7(), path: nil, name: "Work", createdAt: .now, lastOpenedAt: .now)
            let store = try await Task.detached {
                let db = try AppDatabaseManager(path: ":memory:").dataStore
                try await WorkspaceStore(database: db).insertWorkspaceAsync(workspace)
                return ChatThreadStore(dbQueue: db)
            }.value
            let service = ChatSessionEngine(
                runtime: runtime.service,
                historyStore: store,
                agentLocator: PiAgentDirectoryLocator(applicationSupportURL: runtime.rootURL)
            )
            let package = try #require(try AgentPackage.bundled().first { $0.definition.id == "account-analyst" })
            let scope = try #require(AgentSettings.WorkspaceScope(workspaceID: workspace.id, workspaceFolder: "work"))
            var created: [AgentRecord] = []
            for _ in 0 ..< 2 {
                let agent = try await service.orchestrator.createAgent(
                    name: package.definition.identity.name, avatar: package.definition.identity.avatar, color: package.definition.identity.color,
                    soul: package.soul, workerDeniedTools: package.definition.tools.workers.denied,
                    workspaceScope: scope, package: package, activate: false
                )
                created.append(agent)
                let state = try await service.orchestrator.loadAlwaysOnSettings(agent.id)
                #expect(state.timers.count == 1 && state.timers.allSatisfy { !$0.enabled })
                #expect(state.sources.count == 1 && state.sources.allSatisfy { !$0.enabled && $0.cursor == nil })
                let home = try await service.botHome(agent)
                let originalViews = try await service.agentViews(agent.id)
                let app = AgentViewDefinition(name: "Preview", path: "views/preview", command: "node server.js")
                try await service.saveAgentViews(agent.id, definitions: originalViews + [app], replacing: originalViews)
                try await Task.detached {
                    let view = home.appending(path: "views/preview")
                    try FileManager.default.createDirectory(at: view.appending(path: "node_modules"), withIntermediateDirectories: true)
                    try Data("server".utf8).write(to: view.appending(path: "server.js"))
                    try Data("SECRET ENV".utf8).write(to: view.appending(path: ".env"))
                    try Data("DEPENDENCY".utf8).write(to: view.appending(path: "node_modules/dependency.js"))
                    try Data("UNREGISTERED PRIVATE".utf8).write(to: home.appending(path: "views/private.txt"))
                    let work = home.appending(path: "work/Accounts")
                    try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
                    try Data("CUSTOMER SECRET".utf8).write(to: work.appending(path: "README.md"))
                    try Data("PRIVATE MEMORY".utf8).write(to: home.appending(path: "MEMORY.md"))
                }.value
                let exported = try await service.exportAgentPackage(agent.id)
                #expect(exported.files["SOUL.md"] == package.files["SOUL.md"])
                #expect(exported.files["skills/account-analysis/references/assessment.md"] != nil)
                #expect(exported.definition.views.first?.path == "work/Accounts/dashboard.html")
                #expect(!exported.files.values.contains { String(decoding: $0, as: UTF8.self).contains("CUSTOMER SECRET") })
                #expect(!exported.files.keys.contains { $0.hasPrefix("work/") || $0.hasPrefix("memory/") || $0 == "MEMORY.md" })
                #expect(exported.definition.automation.schedules.count == 1)
            }
            #expect(created[0].directory != created[1].directory)
        }

        @Test func importedHTMLViewAssetsSurviveExportWithoutSweepingPrivateFiles() async throws {
            let runtime = TestPiRuntime { _ in TestPiTransport() }
            defer { try? FileManager.default.removeItem(at: runtime.rootURL) }
            let store = try await Task.detached { try ChatThreadStore(dbQueue: AppDatabaseManager(path: ":memory:").dbQueue) }.value
            let service = ChatSessionEngine(
                runtime: runtime.service, historyStore: store,
                agentLocator: PiAgentDirectoryLocator(applicationSupportURL: runtime.rootURL)
            )
            var package = try #require(try AgentPackage.bundled().first { $0.definition.id == "supervisor" })
            package.definition.views = [.init(name: .init(en: "Report"), path: "views/index.html")]
            package.files["views/index.html"] = Data("<a href=\"detail.html\">Detail</a>".utf8)
            let detail = Data("<h1>Detail</h1>".utf8)
            package.files["views/detail.html"] = detail
            package.files["views/assets/icon.bin"] = Data([0, 255, 128])
            package.files["views/removed.html"] = Data("Removed".utf8)
            let agent = try await service.orchestrator.createAgent(
                name: package.definition.identity.name, avatar: package.definition.identity.avatar, color: package.definition.identity.color,
                soul: package.soul, package: package, activate: false
            )
            let home = try await service.botHome(agent)
            let persisted = try await service.agent(agent.id)
            #expect(persisted.settings.packageViewFiles == package.files.keys.filter { $0.hasPrefix("views/") }.sorted())
            let updatedIcon = Data([1, 2, 3])
            try updatedIcon.write(to: home.appending(path: "views/assets/icon.bin"))
            try FileManager.default.removeItem(at: home.appending(path: "views/removed.html"))
            try Data("PRIVATE HTML".utf8).write(to: home.appending(path: "views/private.html"))
            let sourceView = try #require(try await service.agentViews(agent.id).first)
            #expect(try await service.viewHTML(agent.id, view: sourceView, path: "views/detail.html") == detail)
            let snapshot = try await service.exportAgentPackage(agent.id)
            #expect(snapshot.files["views/detail.html"] == detail)
            #expect(snapshot.files["views/assets/icon.bin"] == updatedIcon)
            #expect(snapshot.files["views/removed.html"] == nil)
            #expect(snapshot.files["views/private.html"] == nil)
            let file = runtime.rootURL.appending(path: "html.tar.gz")
            try await service.writeAgentPackage(snapshot, to: file)
            let imported = try await service.readAgentPackage(file)
            let copy = try await service.orchestrator.createAgent(
                name: "Copy", avatar: imported.definition.identity.avatar, color: imported.definition.identity.color,
                soul: imported.soul, package: imported, activate: false
            )
            let copiedView = try #require(try await service.agentViews(copy.id).first)
            #expect(try await service.viewHTML(copy.id, view: copiedView, path: "views/detail.html") == detail)
            try FileManager.default.removeItem(at: home.appending(path: "views/assets/icon.bin"))
            try FileManager.default.createSymbolicLink(atPath: home.appending(path: "views/assets/icon.bin").path, withDestinationPath: "missing")
            await #expect(throws: (any Error).self) { try await service.exportAgentPackage(agent.id) }
        }
    }
#endif
