import DahliaDomain
import DahliaFoundation
import DahliaProviderAccounts
import Foundation
import os

extension PiRuntimeService {

    // MARK: Models

    package func models(forceRefresh: Bool = false) async throws -> [AIModel] {
        try await requireConfigured()
        let models = try await listedModels(forceRefresh: forceRefresh)
        if models.isEmpty {
            let providers = try PiProviderConfiguration.recordedProviders(agentURL: agentLocator.agentURL())
            let accounts = PiProviderConfiguration.bridgedProviderIDs(in: directory)
            if !accounts.isEmpty, accounts.allSatisfy({ providers[$0]?.objectValue?["models"]?.arrayValue?.isEmpty == true }) {
                throw PiRuntimeError.requestedModelUnavailable("")
            }
            throw PiRuntimeError.notLoggedIn
        }
        let choices = modelChoices()
        return models.filter {
            let providerID = String($0.model.prefix { $0 != "/" })
            return PiSubscription(rawValue: providerID) == nil || AgentModelSettings.isSubscriptionModelOn($0.model, choices: choices)
        }
    }

    /// Visibility is app-only: Pi's complete listing still supplies settings and sign-in status.
    package func subscriptionModels(for subscription: PiSubscription) async throws -> [AIModel] {
        try await listedModels(forceRefresh: false).filter { $0.model.hasPrefix("\(subscription.rawValue)/") }
    }

    package func subscriptionModelChoicesDidChange() {
        notifyModelsDidChange()
    }

    /// One Pi listing per account at a time, joined by every caller and cancelled when every caller is. A listing
    /// that started before an invalidation (a sign-in, a model switch in Agents settings) is neither cached nor
    /// returned: its callers list again, so a slower old listing cannot replace a newer one. An empty list (nothing
    /// signed in, gateway unreachable) is listed again next time.
    func listedModels(forceRefresh: Bool) async throws -> [AIModel] {
        if !forceRefresh, let cachedModels { return cachedModels }
        let generation = modelGeneration
        let load = modelLoad?.task ?? Task {
            try await self.availableModels()
        }
        if gatewayRefresh == nil {
            gatewayRefresh = Task { await self.refreshGateways() }
        }
        modelLoad = (load, (modelLoad?.waiters ?? 0) + 1)
        let result = await withTaskCancellationHandler {
            await Result {
                try await load.value
            }
        } onCancel: {
            Task { await self.leaveModelLoad(load) }
        }
        if modelLoad?.task == load { modelLoad = nil }
        if generation != modelGeneration, !Task.isCancelled {
            return try await listedModels(forceRefresh: false)
        }
        let models = try result.get()
        if generation == modelGeneration, !models.isEmpty { cachedModels = models }
        return models
    }

    func leaveModelLoad(_ load: Task<[AIModel], any Error>) {
        guard modelLoad?.task == load else { return }
        modelLoad?.waiters -= 1
        if modelLoad?.waiters == 0 {
            modelLoad = nil
            load.cancel()
        }
    }

    func invalidateModels() {
        cachedModels = nil
        modelLoad = nil
        modelGeneration += 1
        notifyModelsDidChange()
    }

    func notifyModelsDidChange() {
        modelChanges.advance()
    }

    // MARK: Unity AI Gateway models

    /// Classifiers are not chat models. Discover OpenJev through the account's gateway services instead.
    package func autoReviewTriage(forceRefresh: Bool = false) async throws -> JSONValue? {
        guard contextStore.isConfigured else { throw CancellationError() }
        let agentURL = try agentLocator.agentURL()
        let cacheURL = agentURL.appending(path: "auto-review-triage.json")
        let gateways = gateways(agentURL: agentURL)
        if !forceRefresh {
            guard let data = FileManager.default.contents(atPath: cacheURL.path),
                  let configuration = try? JSONDecoder().decode(JSONValue.self, from: data),
                  gateways.contains(where: { $0.id == configuration.objectValue?["provider"]?.stringValue })
            else { return nil }
            return configuration
        }
        for gateway in gateways {
            let services: [JSONValue]
            do {
                services = try await modelServices(gateway)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                continue
            }
            guard !Task.isCancelled, contextStore.isConfigured else { throw CancellationError() }
            if let configuration = AgentAutoReviewSettings.triageConfiguration(services: services, gateway: gateway) {
                try JSONEncoder().encode(configuration).write(to: cacheURL, options: .atomic)
                return configuration
            }
        }
        return nil
    }

    /// The account's gateways: its Databricks provider accounts, then the workspaces added before those were.
    func gateways(agentURL _: URL) -> [AgentMCPProvider] {
        let connections = directory.accounts.compactMap(\.databricksConnectionID)
        let own = directory.databricksConnections()
            .filter { connections.contains($0.id) }
            .map { AgentMCPProvider(workspaceURL: $0.workspaceURL) }
        return own + gatewayWorkspaces().filter { added in !own.contains { $0.id == added.id } }
    }

    /// Lists each signed-in gateway's models in Unity Catalog in the background, once per activation or sign-in, so new
    /// ones appear without an app update. Model listings never wait for it: they read `models.json`, and when a gateway's
    /// answer changes `models.json`, model pickers reload. A gateway that does not answer keeps its saved list.
    func refreshGateways() async {
        guard let agentURL = try? agentLocator.agentURL() else { return }
        let signedIn = (try? signedInProviderIDs()) ?? []
        let gateways = gateways(agentURL: agentURL).filter { $0.isAccount(in: directory) || signedIn.contains($0.id) }
        await withTaskGroup { group in
            for gateway in gateways {
                group.addTask { try? await self.listGateway(gateway, agentURL: agentURL) }
            }
        }
        if (try? writeGateways()) == true { invalidateModels() }
    }

    /// Lists a gateway's models and saves the answer, joining a listing of the same gateway that is already running.
    func listGateway(_ gateway: AgentMCPProvider, agentURL: URL) async throws {
        let listing = gatewayListings[gateway.id] ?? Task {
            try await self.modelServices(gateway)
        }
        gatewayListings[gateway.id] = listing
        let result = await Result {
            try await listing.value
        }
        let isCurrent = gatewayListings[gateway.id] == listing
        if isCurrent { gatewayListings[gateway.id] = nil }
        // Every caller that joined sees the listing's failure, such as a sign-in the Models tab must report.
        let services = try result.get()
        // Only the current listing saves: not one superseded by an activation or sign-in, nor a joined caller again.
        guard isCurrent else { return }
        try PiProviderConfiguration.saveGatewayServices(
            services, providerID: gateway.id, agentURL: agentURL, catalogData: Data(contentsOf: resourceURL("databricks-models.json"))
        )
    }

    /// The background listing of the gateways in this activation, for tests to await.
    package func currentGatewayRefresh() -> Task<Void, Never>? {
        gatewayRefresh
    }

    /// A gateway's models for Agents settings, on and off, from its saved list; it is listed first when it has none yet
    /// or Agents settings retries. `models.json`, and so Pi, holds only those turned on.
    package func gatewayModels(
        provider: AgentMCPProvider,
        forceRefresh: Bool
    ) async throws -> [PiProviderConfiguration.DatabricksModel] {
        let agentURL = try agentLocator.agentURL()
        if forceRefresh || PiProviderConfiguration.gatewayServices(agentURL: agentURL)[provider.id] == nil {
            try await listGateway(provider, agentURL: agentURL)
            if try writeGateways() { invalidateModels() }
        }
        return try PiProviderConfiguration.databricksModels(
            workspaceURL: provider.workspaceURL,
            services: PiProviderConfiguration.gatewayServices(agentURL: agentURL)[provider.id],
            providerID: provider.id,
            isProviderAccount: provider.isAccount(in: directory),
            catalogData: Data(contentsOf: resourceURL("databricks-models.json"))
        )
    }

    /// Applies a switch from Agents settings: `models.json` takes the account's choices from the saved lists, with no
    /// network, and model pickers reload.
    package func applyGatewayModelChoices() throws {
        try writeGateways()
        invalidateModels()
    }

    /// Writes every gateway's models turned on to `models.json` from its saved list (the bundled one before it first
    /// answers), and drops workspaces no longer added. A gateway with every model off keeps its provider (the workspace
    /// and sign-in) without models. Returns whether a gateway's entry changed.
    @discardableResult
    func writeGateways() throws -> Bool {
        let agentURL = try agentLocator.agentURL()
        let saved = PiProviderConfiguration.gatewayServices(agentURL: agentURL)
        let choices = modelChoices()
        var providers: [String: JSONValue] = [:]
        for gateway in gateways(agentURL: agentURL) {
            let models = try PiProviderConfiguration.databricksModels(
                workspaceURL: gateway.workspaceURL,
                services: saved[gateway.id],
                providerID: gateway.id,
                isProviderAccount: gateway.isAccount(in: directory),
                catalogData: Data(contentsOf: resourceURL("databricks-models.json"))
            )
            providers.merge(PiProviderConfiguration.databricksProviders(
                models,
                choices: choices,
                workspaceURL: gateway.workspaceURL,
                providerID: gateway.id
            )) { $1 }
        }
        var changed = false
        try PiProviderConfiguration.updateProviders(agentURL: agentURL) { current in
            let isGateway = { (id: String) in
                PiProviderConfiguration.isAddedWorkspace(id) || id == PiProviderConfiguration.legacyDatabricksProviderID
            }
            changed = current.filter { isGateway($0.key) } != providers
            current = current.filter { !isGateway($0.key) }.merging(providers) { $1 }
        }
        return changed
    }

    func availableModels() async throws -> [AIModel] {
        let cwd = try agentLocator.agentURL()
        let connection = try await connect(.init(mode: .control, cwd: cwd, arguments: ["--no-session", "--no-tools"]))
        let result = await Result {
            try await connection.request("get_available_models", timeout: Self.controlTimeout)
        }
        await close(connection)
        let providerIDs = Set(PiProviderConfiguration.providerIDs(in: directory))
        let models = try (result.get().objectValue?["models"]?.arrayValue ?? [])
            .compactMap(\.objectValue)
            // A workspace added in Agents settings is named by its host, the only provider IDs with a dot.
            .filter { $0["provider"]?.stringValue.map { providerIDs.contains($0) || PiProviderConfiguration.isAddedWorkspace($0) } == true }
            .compactMap(PiProviderConfiguration.aiModel)
        // The account's own providers come first, so every "first available model" fallback (summary, chat, image
        // analysis) stays on them rather than on another organization's gateway the user did not name.
        let directory = directory
        let isOwn = { (model: AIModel) in PiProviderConfiguration.isOwnProvider(model.model.prefix { $0 != "/" }, directory: directory) }
        return models.filter(isOwn) + models.filter { !isOwn($0) }
    }

}
