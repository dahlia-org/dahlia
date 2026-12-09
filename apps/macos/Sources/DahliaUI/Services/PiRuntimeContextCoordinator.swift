import DahliaAI
import DahliaDomain
import DahliaFoundation
import DahliaProviderAccounts
import Foundation

package actor PiRuntimeContextCoordinator {
    private var repository: MeetingRepository?
    private let agentLocator: PiAgentDirectoryLocator
    private let databricksClient: DatabricksOAuthService
    private let service: PiRuntimeService
    private let contextStore: PiRuntimeContextStore
    private let refreshTracing: @Sendable () async -> Void
    private let refreshChats: @Sendable () async -> Void
    private var activationGeneration = 0
    /// Whether this coordinator wrote the configuration the store reports.
    private var hasConfigured = false

    package init(
        agentLocator: PiAgentDirectoryLocator = PiAgentDirectoryLocator(),
        databricksClient: DatabricksOAuthService = .browser(),
        service: PiRuntimeService,
        contextStore: PiRuntimeContextStore? = nil,
        refreshTracing: @escaping @Sendable () async -> Void = {},
        refreshChats: @escaping @Sendable () async -> Void = {}
    ) {
        self.agentLocator = agentLocator
        self.databricksClient = databricksClient
        self.service = service
        self.contextStore = contextStore ?? service.contextStore
        self.refreshTracing = refreshTracing
        self.refreshChats = refreshChats
    }

    package func configure(dbQueue: any WriteDatabase) {
        repository = MeetingRepository(dbQueue: dbQueue)
    }

    /// Writes Pi's configuration for the app's account once; later calls return at once.
    package func activate() async throws {
        guard !contextStore.isConfigured || !hasConfigured else { return }
        activationGeneration += 1
        let generation = activationGeneration
        contextStore.beginActivation()
        do {
            try await service.reloadConfiguration(applyingContext: {
                try await self.configure(generation: generation)
            }, interruptActiveOperations: true)
        } catch {
            if generation == activationGeneration { contextStore.activationFailed() }
            throw error
        }
    }

    /// Writes the providers again after a provider account was added or removed. Pi reads them when it starts: each new
    /// process has them, and chats reopen with them as their turns end (`ChatSessionEngine`), so no running work stops.
    package func providerAccountsDidChange() async throws {
        // A Dahlia sign-in or sign-out changes which tracing destinations exist.
        await refreshTracing()
        guard hasConfigured else { return }
        activationGeneration += 1
        let generation = activationGeneration
        contextStore.beginActivation()
        do {
            try await service.reloadConfiguration(applyingContext: {
                try await self.configure(generation: generation)
            })
        } catch {
            if generation == activationGeneration { contextStore.activationFailed() }
            throw error
        }
        await refreshChats()
    }

    private func configure(generation: Int) async throws {
        try Task.checkCancellation()
        guard generation == activationGeneration else { throw CancellationError() }

        let agentURL = try agentLocator.agentURL()
        // Subscriptions use Pi's built-in catalog, and workspaces added in Agents settings keep their entries, so only
        // the provider accounts the app holds the credential for are written.
        let accounts = service.directory.modelAccounts
        var providers: [String: JSONValue] = [:]
        for account in accounts {
            try await providers.merge(piProviders(for: account, agentURL: agentURL)) { $1 }
        }
        // A removed connection's provider goes, so Pi stops offering its models; a workspace added before keeps its own.
        let kept = Set(PiProviderConfiguration.bridgedProviderIDs(in: service.directory))
            .union(service.preferences.withDefaults { AgentMCPSettings.load(defaults: $0) }.providers.map(\.id))
        try Task.checkCancellation()
        guard generation == activationGeneration else { throw CancellationError() }
        try PiProviderConfiguration.updateProviders(agentURL: agentURL) { recorded in
            recorded = recorded.filter { id, _ in
                kept.contains(id) || !(PiProviderConfiguration.isAddedWorkspace(id) || id == PiProviderConfiguration.legacyDatabricksProviderID
                    // The retired Dahlia Server provider, left in models.json by earlier versions.
                    || id == "dahlia")
            }
            recorded.merge(providers) { $1 }
        }
        hasConfigured = true
        try Task.checkCancellation()
        guard generation == activationGeneration else { throw CancellationError() }
        contextStore.apply(providers: accounts, directory: service.directory)
    }

    /// One provider account's entries in `models.json`; empty keeps them as recorded.
    private func piProviders(
        for account: ProviderAccount,
        agentURL: URL
    ) async throws -> [String: JSONValue] {
        switch account {
        case .google: return [:]
        case let .databricks(connectionID):
            // The routes are paths; the connection's provider gets them on its workspace's host, with the models turned
            // on in Agents settings, from the gateway's saved list (the bundled one before it first answers).
            let connection = try await databricksClient.connection(id: connectionID)
            let workspaceURL = try databricksClient.normalizedWorkspaceURL(connection.host)
            let providerID = AgentMCPProvider.id(for: workspaceURL)
            return try PiProviderConfiguration.databricksProviders(
                PiProviderConfiguration.databricksModels(
                    resources: service.resources,
                    workspaceURL: workspaceURL,
                    services: PiProviderConfiguration.gatewayServices(agentURL: agentURL)[providerID],
                    providerID: providerID,
                    isProviderAccount: true
                ),
                choices: service.preferences.withDefaults { AgentModelSettings.choices(defaults: $0) },
                workspaceURL: workspaceURL,
                providerID: providerID
            )
        }
    }
}
