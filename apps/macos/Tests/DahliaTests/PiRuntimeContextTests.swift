import DahliaFoundation
import DahliaProviderAccounts
import DahliaStorage
import Foundation
import Synchronization
import Testing
@testable import Dahlia
@testable import DahliaAI
@testable import DahliaDomain
@testable import DahliaUI

@MainActor
struct PiRuntimeContextTests {
    @Test(arguments: [false, true])
    func queuedActivationWaitsWithoutDependingOnAUIModel(fails: Bool) async {
        let store = PiRuntimeContextStore()
        store.prepareActivationIfNeeded()
        var started = false
        var finished = false
        var failure: (any Error)?
        let waiter = Task {
            started = true
            defer { finished = true }
            do { try await store.waitUntilActive() } catch { failure = error }
        }
        #expect(await pollUntil { started })
        #expect(!finished)
        if fails { store.activationFailed() } else { store.apply() }
        let completed = await pollUntil { finished }
        waiter.cancel()
        await waiter.value
        #expect(completed)
        #expect((failure as? AIConfigurationError == .accountNotReady) == fails)
        if !fails {
            let generation = store.configuration.generation
            store.prepareActivationIfNeeded()
            #expect(store.isConfigured)
            #expect(store.configuration.generation == generation)
        }
    }

    @Test(arguments: [false, true])
    func selectedProviderWaitsForActivationResult(fails: Bool) async {
        let pi = TestPiRuntime { _ in TestPiTransport() }
        let store = pi.contextStore
        store.beginActivation()
        var started = false
        var finished = false
        var failure: (any Error)?
        let waiter = Task {
            started = true
            defer { finished = true }
            do {
                try await pi.service.requireConfigured()
            } catch {
                failure = error
            }
        }
        #expect(await pollUntil { started })
        #expect(!finished)
        #expect(!store.isConfigured)
        if fails {
            store.activationFailed()
        } else {
            store.apply()
        }
        let completed = await pollUntil { finished }
        waiter.cancel()
        await waiter.value
        #expect(completed)
        if fails {
            #expect(failure as? AIConfigurationError == .accountNotReady)
        } else {
            #expect(failure == nil)
        }
    }

    @Test
    func prepareNormalizesEffortAfterFallingBackToAnAvailableModel() async throws {
        let service = TestChatService(mode: .complete)
        let settings = AppSettings()
        settings.currentWorkspace = WorkspaceRecord(
            id: .v7(),
            path: "/tmp/model-fallback",
            name: "Model Fallback",
            createdAt: .now,
            lastOpenedAt: .now
        )
        let suite = "ModelFallback-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let workspaceSettings = WorkspaceAISettingsModel(setupDefaults: defaults, activateRuntime: { _ in })
        try workspaceSettings.activate(workspace: #require(settings.currentWorkspace))
        workspaceSettings.chatModelID = "unavailable-model"
        workspaceSettings.chatReasoningEffort = "high"
        let session = ChatSessionModel(
            modelID: "unavailable-model",
            effort: "high",
            service: service,
            settings: settings,
            workspaceSettings: workspaceSettings
        )

        await session.prepare()

        #expect(session.selectedModelID == "default-model")
        #expect(session.selectedEffort == "medium")
        #expect(workspaceSettings.chatModelID == "unavailable-model")
        #expect(workspaceSettings.chatReasoningEffort == "high")

    }

    @Test
    func localAccountWritesTheDatabricksGatewaysAndStopsTheRunningPi() async throws {
        let connection = DatabricksConnection(id: UUID(), host: "https://dbc.example.com")
        let memory = DatabricksTestStorage(connection: connection)
        let databricksClient = DatabricksOAuthService(
            directory: TestProviderAccounts.directory,
            storage: memory.storage,
            authorize: { _ in throw OAuthError.browserCouldNotOpen }
        )
        let log = TestPiTransportLog()
        let pi = TestPiRuntime { options in
            let transport = options.mode == .control
                ? TestPiTransport(reply: TestPiRuntime.modelsReply([TestPiTransport.model(provider: "openai", id: "gpt-test")]))
                : TestPiTransport()
            log.append(transport)
            return transport
        }
        defer { try? FileManager.default.removeItem(at: pi.rootURL) }
        let locator = PiAgentDirectoryLocator(applicationSupportURL: pi.rootURL)
        let coordinator = PiRuntimeContextCoordinator(
            agentLocator: locator,
            databricksClient: databricksClient,
            service: pi.service,
            contextStore: pi.contextStore
        )
        let generation = Task {
            try await pi.service.generate(.init(
                model: nil,
                developerInstructions: "Summarize.",
                inputs: [.text("Transcript")],
                outputSchema: Data(#"{"type":"object"}"#.utf8)
            ))
        }
        let summary = await log.transport(at: 1)
        _ = await summary.command("prompt")

        // The app's one account uses every Databricks connection, so switching to it writes their gateways.
        pi.service.directory.setDatabricksConnections([connection])
        try await TestProviderAccounts.$connections.withValue([
            .init(id: connection.id, workspaceURL: #require(URL(string: connection.host))),
        ]) {
            try await coordinator.activate()
        }

        await #expect(throws: CancellationError.self) { try await generation.value }
        #expect(await summary.isClosed)
        #expect(pi.contextStore.isConfigured)
        let models = try String(contentsOf: locator.agentURL().appending(path: "models.json"), encoding: .utf8)
        #expect(models.contains("https:\\/\\/dbc.example.com\\/ai-gateway\\/anthropic") || models
            .contains("https://dbc.example.com/ai-gateway/anthropic"))
    }

    @Test
    func activationRemovesTheRetiredDahliaServerProvider() async throws {
        let pi = TestPiRuntime { _ in TestPiTransport() }
        defer { try? FileManager.default.removeItem(at: pi.rootURL) }
        let database = try AppDatabaseManager(path: ":memory:")
        let locator = PiAgentDirectoryLocator(applicationSupportURL: pi.rootURL)
        let coordinator = PiRuntimeContextCoordinator(
            agentLocator: locator,
            databricksClient: DatabricksOAuthService(
                directory: TestProviderAccounts.directory,
                storage: DatabricksTestStorage(connection: nil).storage,
                authorize: { _ in throw OAuthError.browserCouldNotOpen }
            ),
            service: pi.service,
            contextStore: pi.contextStore
        )
        await coordinator.configure(dbQueue: database.dataStore)
        let modelsURL = try locator.agentURL().appending(path: "models.json")
        try FileManager.default.createDirectory(at: modelsURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(#"{"providers":{"dahlia":{"baseUrl":"https://offline.dahlia.test/api/v1","models":[{"id":"kept"}]}}}"#.utf8)
            .write(to: modelsURL)

        try await TestProviderAccounts.$connections.withValue([]) {
            try await coordinator.activate()
        }

        #expect(try !String(contentsOf: modelsURL, encoding: .utf8).contains("offline.dahlia.test"))
    }
}
