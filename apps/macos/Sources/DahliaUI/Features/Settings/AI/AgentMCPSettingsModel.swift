import DahliaAI
import DahliaDomain
import DahliaFoundation
import DahliaProviderAccounts
import Foundation
import Observation

/// The open account's Unity AI Gateway sign-ins (Databricks workspaces) and the MCP servers registered on them. Pi
/// stores each sign-in's credential; this model saves only the registrations and asks Pi to sign in, list, or sign out.
@MainActor
@Observable
package final class AgentMCPSettingsModel {
    package private(set) var settings: AgentMCPSettings
    package private(set) var signedInProviderIDs: Set<String> = []
    /// A Databricks account's own workspace, whose Unity AI Gateway serves its models too.
    /// The account's Databricks provider accounts, whose sign-ins the app holds.
    package private(set) var accountProviders: [AgentMCPProvider] = []
    /// The sign-in in progress, from adding a workspace or signing in again.
    package private(set) var signingInProviderID: String?
    package private(set) var removingProviderID: String?
    /// Providers whose services are being listed, and the last listing's failure for each.
    package private(set) var listingProviderIDs: Set<String> = []
    package private(set) var listingErrors: [String: any Error] = [:]
    private var pendingServiceRefreshIDs: Set<String> = []
    /// Live credential states only; a saved catalog must not imply a current sign-in.
    private var serviceSignInStates: [String: [String: AgentMCPService.SignInState]] = [:]
    package var errorMessage: String?

    private let oauth: DatabricksOAuthService
    package var modelChanges: RevisionSignal { service.modelChanges }
    private let service: PiRuntimeService
    private let urlOpener: any LoginURLOpening
    private let preferences: PreferencesAccess
    private let signInWorkspace: @Sendable (String) async throws -> DatabricksConnection

    package init(
        service: PiRuntimeService,
        urlOpener: any LoginURLOpening = WorkspaceLoginURLOpener(),
        defaults: UserDefaults? = nil,
        oauth: DatabricksOAuthService? = nil,
        signInWorkspace: (@Sendable (String) async throws -> DatabricksConnection)? = nil
    ) {
        let preferences = defaults.map { PreferencesAccess(defaults: $0) } ?? service.preferences
        let oauth = oauth ?? .browser(accounts: ProviderAccountDatabase(directory: service.directory))
        self.oauth = oauth
        self.service = service
        self.urlOpener = urlOpener
        self.preferences = preferences
        self.signInWorkspace = signInWorkspace ?? { try await oauth.signIn(workspaceURL: $0) }
        settings = preferences.agentMCPSettings
    }

    /// The workspaces MCP servers can be added from: the account's own first, then those signed in to for MCP.
    package var selectableProviders: [AgentMCPProvider] {
        accountProviders + settings.providers
            .filter { added in !added.isAccount(in: oauth.directory) && !accountProviders.contains { $0.id == added.id } }
    }

    package func isAccount(_ provider: AgentMCPProvider) -> Bool { provider.isAccount(in: oauth.directory) }

    /// The account's own workspace needs no sign-in here; it uses the account's.
    package func isSignedIn(_ provider: AgentMCPProvider) -> Bool {
        provider.isAccount(in: oauth.directory) || signedInProviderIDs.contains(provider.id)
    }

    /// Lists the account's Databricks provider accounts, so their MCPs can be added too.
    package func loadAccountProviders() {
        settings = preferences.agentMCPSettings
        let connections = oauth.directory.accounts.compactMap(\.databricksConnectionID)
        accountProviders = oauth.directory.databricksConnections()
            .filter { connections.contains($0.id) }
            .map { AgentMCPProvider(workspaceURL: $0.workspaceURL) }
    }

    package var isBusy: Bool {
        signingInProviderID != nil || removingProviderID != nil
    }

    package func servers(of provider: AgentMCPProvider) -> [AgentMCPServer] {
        settings.servers.filter { $0.providerID == provider.id }
    }

    /// Reads which sign-ins Pi holds a credential for. A held credential can still fail to refresh; chat reports that.
    package func refreshSignInState() async {
        signedInProviderIDs = await (try? service.signedInProviderIDs()) ?? []
    }

    /// Adds a workspace as a provider account: the app signs in and holds its credential, like the
    /// Providers page. A workspace added before, whose sign-in Pi held, keeps its host, so its servers and models carry over.
    package func addWorkspace(workspaceURL: String) async throws -> AgentMCPProvider {
        let url = try oauth.normalizedWorkspaceURL(workspaceURL)
        // Chat tells a workspace's provider from Pi's own (`openai`, `anthropic`) by the dot in its host.
        guard url.host()?.contains(".") == true else { throw AIConfigurationError.invalidDatabricksWorkspaceURL }
        loadAccountProviders()
        if accountProviders.contains(where: { $0.host == url.host() }) {
            throw AgentMCPSettingsError(message: L10n.mcpWorkspaceIsAccount)
        }
        let connection = try await signInWorkspace(url.absoluteString)
        loadAccountProviders()
        return AgentMCPProvider(workspaceURL: URL(string: connection.host) ?? url)
    }

    package func signIn(_ provider: AgentMCPProvider) async throws {
        signingInProviderID = provider.id
        serviceSignInStates[provider.id] = nil
        defer { signingInProviderID = nil }
        try await service.signIn(provider) { url in
            await self.openLoginURL(url)
        }
        await refreshSignInState()
    }

    private func openLoginURL(_ url: URL) -> Bool {
        urlOpener.open(url)
    }

    /// Opens the sign-in of the connection behind a service, such as GitHub, in the browser.
    package func signInToService(_ service: String, of provider: AgentMCPProvider) async throws {
        try await self.service.signInToService(service, of: provider) { url in
            await self.openLoginURL(url)
        }
        await refreshServices(of: provider)
    }

    /// The MCP services the workspace's Unity AI Gateway offers this sign-in, by full name.
    package func services(of provider: AgentMCPProvider) async throws -> [AgentMCPService] {
        try await service.mcpServices(
            provider,
            enabledServices: servers(of: provider).map(\.service).filter(AgentMCPService.requiresUserSignIn)
        )
    }

    /// The provider's services as last listed, with any registered service the listing no longer shows.
    package func listedServices(of provider: AgentMCPProvider) -> [String] {
        Array(Set((settings.listedServices?[provider.id] ?? [])
                + (settings.manualServices?[provider.id] ?? []) + servers(of: provider).map(\.service))).sorted()
    }

    package func comment(for service: String, of provider: AgentMCPProvider) -> String? {
        settings.serviceComments?[provider.id]?[service]
    }

    package func signInState(for service: String, of provider: AgentMCPProvider) -> AgentMCPService.SignInState {
        guard servers(of: provider).contains(where: { $0.service == service }) else { return .unknown }
        return serviceSignInStates[provider.id]?[service] ?? .unknown
    }

    /// Lists the provider's services again and keeps the result; a failure keeps the last list and is reported.
    package func refreshServices(of provider: AgentMCPProvider) async {
        guard !listingProviderIDs.contains(provider.id) else {
            pendingServiceRefreshIDs.insert(provider.id)
            return
        }
        listingProviderIDs.insert(provider.id)
        defer {
            listingProviderIDs.remove(provider.id)
            pendingServiceRefreshIDs.remove(provider.id)
        }
        repeat {
            pendingServiceRefreshIDs.remove(provider.id)
            serviceSignInStates[provider.id] = nil
            do {
                let services = try await self.services(of: provider)
                try Task.checkCancellation()
                // A workspace removed while it was listed keeps no list.
                guard selectableProviders.contains(provider) else { return }
                listingErrors[provider.id] = nil
                serviceSignInStates[provider.id] = Dictionary(uniqueKeysWithValues: services.map { ($0.name, $0.signInState ?? .unknown) })
                settings.listedServices = (settings.listedServices ?? [:]).merging([provider.id: services.map(\.name).sorted()]) { $1 }
                settings.serviceComments = (settings.serviceComments ?? [:]).merging([
                    provider.id: services.reduce(into: settings.serviceComments?[provider.id] ?? [:]) { comments, service in
                        if service.metadataUnavailable != true { comments[service.name] = service.comment?.nilIfBlank }
                    },
                ]) { $1 }
                preferences.agentMCPSettings = settings
            } catch is CancellationError {
                // Leaving the tab stops the listing and any queued follow-up; the last list stays.
                return
            } catch {
                listingErrors[provider.id] = error
            }
        } while pendingServiceRefreshIDs.contains(provider.id) && !Task.isCancelled
    }

    /// Registers an explicitly named Unity Catalog service without enumerating other schemas, as `enableService` names it.
    package func addService(_ input: String, to provider: AgentMCPProvider, name: String? = nil, replacing existing: AgentMCPServer? = nil) throws {
        let service = try Self.validatedServiceName(input)
        try enableService(service, of: provider, name: name, replacing: existing)
        var manual = settings.manualServices ?? [:]
        manual[provider.id] = Array(Set((manual[provider.id] ?? []) + [service])).sorted()
        settings.manualServices = manual
        preferences.agentMCPSettings = settings
    }

    /// A fully qualified Unity Catalog name, `catalog.schema.service`.
    package static func validatedServiceName(_ input: String) throws -> String {
        let service = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = service.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3, parts.allSatisfy({ !$0.isEmpty && $0.count <= 255 && $0.wholeMatch(of: /[A-Za-z0-9_-]+/) != nil }) else {
            throw AgentMCPSettingsError(message: L10n.mcpServiceNameInvalid)
        }
        return service
    }

    /// The server holding the name a service would take when turned on: another `github` for `system.ai.github`.
    package func conflictingServer(for service: String, of provider: AgentMCPProvider) -> AgentMCPServer? {
        guard !servers(of: provider).contains(where: { $0.service == service }) else { return nil }
        let name = AgentMCPSettings.baseName(for: service)
        return settings.servers.first { $0.name == name }
    }

    /// Turns a service on as `name`, in place of `existing`, which turns off and gives up its name, or with a name of
    /// its own (`github`, then `github_2`, ...).
    package func enableService(
        _ service: String,
        of provider: AgentMCPProvider,
        name: String? = nil,
        replacing existing: AgentMCPServer? = nil
    ) throws {
        guard !servers(of: provider).contains(where: { $0.service == service }) else { return }
        if let existing { release(existing) }
        try addServers([service: name ?? existing?.name ?? settings.defaultName(for: service)], to: provider)
    }

    /// A directly configured server stays, off and renamed, since removing it would lose its configuration.
    private func release(_ server: AgentMCPServer) {
        guard var direct = server.direct, let index = settings.servers.firstIndex(where: { $0.id == server.id }) else {
            return remove(server)
        }
        direct.isEnabled = false
        settings.servers[index].direct = direct
        settings.servers[index].name = settings.defaultName(for: server.name)
        preferences.agentMCPSettings = settings
    }

    /// Turns a service on with a name of its own (`github`, then `github_2`, ...), or off, removing its server.
    package func setService(_ service: String, enabled: Bool, of provider: AgentMCPProvider) throws {
        if enabled {
            try enableService(service, of: provider)
        } else if let server = servers(of: provider).first(where: { $0.service == service }) {
            remove(server)
        }
    }

    /// Registers servers on a workspace, keyed by service with each one's server name. Nothing is saved if a name is
    /// invalid, taken, or given twice.
    package func addServers(_ names: [String: String], to provider: AgentMCPProvider) throws {
        var added = settings
        // The account's own workspace is saved with its first server, so chat knows its URL.
        if !added.providers.contains(where: { $0.id == provider.id }) { added.providers.append(provider) }
        for (service, name) in names.sorted(by: { $0.key < $1.key }) {
            if let error = added.nameError(name) { throw AgentMCPSettingsError(message: error) }
            added.servers.append(AgentMCPServer(id: .v7(), name: name, providerID: provider.id, service: service))
        }
        if provider.isAccount(in: oauth.directory) { preferences.allowMCPProviderAccount(provider.id) }
        settings = added
        preferences.agentMCPSettings = settings
    }

    /// Servers configured directly over stdio or HTTP, in the order they were added.
    package var directServers: [AgentMCPServer] {
        settings.servers.filter { $0.direct != nil }
    }

    /// Keeps the name on edit; a changed connection retires the registration's durable Source grants.
    package func saveDirectServer(
        name input: String,
        _ configuration: AgentMCPDirectConfiguration,
        replacing existing: AgentMCPServer? = nil
    ) throws {
        if let error = configuration.error { throw AgentMCPSettingsError(message: error) }
        if let existing, let index = settings.servers.firstIndex(where: { $0.id == existing.id }) {
            let current = settings.servers[index]
            settings.servers[index] = AgentMCPServer(
                id: current.direct?.piEntry == configuration.piEntry ? current.id : .v7(),
                name: current.name, providerID: current.providerID, service: current.service, direct: configuration
            )
        } else {
            let name = input.trimmingCharacters(in: .whitespacesAndNewlines)
            if let error = settings.nameError(name) { throw AgentMCPSettingsError(message: error) }
            settings.servers.append(AgentMCPServer(id: .v7(), name: name, providerID: nil, service: name, direct: configuration))
        }
        preferences.agentMCPSettings = settings
    }

    package func setDirectServer(_ server: AgentMCPServer, enabled: Bool) {
        guard var configuration = server.direct else { return }
        configuration.isEnabled = enabled
        try? saveDirectServer(name: server.name, configuration, replacing: server)
    }

    package func remove(_ server: AgentMCPServer) {
        settings.servers.removeAll { $0.id == server.id }
        // The account's own workspace stays only while it has servers; its sign-in is the account's, so nothing signs out.
        let servers = settings.servers
        settings.providers.removeAll { provider in provider.isAccount(in: oauth.directory) && !servers.contains { $0.providerID == provider.id } }
        preferences.agentMCPSettings = settings
    }

    /// Removes the workspace with its servers, then signs out so Pi deletes its credential. The removal does not wait
    /// for Pi, so a Pi that cannot start does not keep the workspace; its sign-out failure is reported.
    package func remove(_ provider: AgentMCPProvider) async {
        removingProviderID = provider.id
        defer { removingProviderID = nil }
        errorMessage = nil
        settings.servers.removeAll { $0.providerID == provider.id }
        settings.providers.removeAll { $0.id == provider.id }
        settings.listedServices?[provider.id] = nil
        settings.serviceComments?[provider.id] = nil
        settings.manualServices?[provider.id] = nil
        serviceSignInStates[provider.id] = nil
        preferences.agentMCPSettings = settings
        // Its models leave models.json now, even if the sign-out below fails and its credential stays.
        try? await service.applyGatewayModelChoices()
        do {
            try await service.signOut(provider)
        } catch {
            errorMessage = error.localizedDescription
        }
        await refreshSignInState()
    }
}
