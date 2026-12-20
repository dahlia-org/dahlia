#if canImport(Testing)
    import DahliaFoundation
    import DahliaStorage
    import Foundation
    import Testing
    @testable import DahliaAI
    @testable import DahliaDomain

    extension AlwaysOnRuntimeTests.DahliaBotRuntimeTests {
        @Test(arguments: [nil, AgentSettings.WorkspaceScope.all, .init(workspaceID: .v7(), workspaceFolder: "selected")])
        func workersKeepPageFetchingWithSearchDisabled(workspaceScope: AgentSettings.WorkspaceScope?) async throws {
            let db = try AppDatabaseManager(path: ":memory:").dbQueue
            let fixture = try fixture(db: db, provider: AppAccount.key, calls: [
                .bot: [threadCall("thread_launch", [
                    "title": .string("Read URL"), "message": .string("Read the supplied page"), "client_request_id": .string("fetch"),
                ])],
            ], holdsLaunched: false)
            defer { cleanUp(fixture) }
            try await fixture.service.orchestrator.changeAgentSettings(fixture.agentID) {
                $0.workspaceScope = workspaceScope
            }
            let agentURL = try PiAgentDirectoryLocator(applicationSupportURL: fixture.pi.rootURL).agentURL()
            let entry = AgentWebAccessSettings.entryURL(agentURL: agentURL)
            try FileManager.default.createDirectory(at: entry.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data().write(to: entry)
            try AgentWebAccessSettings.save(.init(webSearchEnabled: false), agentURL: agentURL)
            _ = try recordMail(fixture, excerpt: "Read the supplied URL")
            await fixture.service.orchestrator.drainAlwaysOn()
            #expect(await pollUntil { fixture.pi.launches.all.contains { $0.profile == .interactive && $0.mode == .chat } })
            let launch = try #require(fixture.pi.launches.all.first { $0.profile == .interactive && $0.mode == .chat })
            #expect(launch.environment["DAHLIA_PI_WEB_ACCESS"] == entry.path)
        }

    }
#endif
