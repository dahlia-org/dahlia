import DahliaDomain
import DahliaFoundation
import DahliaProviderAccounts
import Foundation
import os

/// Starts the installed Pi for the selected account. Each summary, model listing, and sign-in uses its
/// own short-lived process; chat keeps one process per open thread (see `ChatSessionEngine`).
package actor PiRuntimeService {
    package nonisolated static let summaryTimeout = Duration.seconds(610)
    package nonisolated static let controlTimeout = Duration.seconds(30)
    package nonisolated static let loginTimeout = Duration.seconds(600)

    /// Posted when listed models may have changed (sign-in, sign-out, account switch); model pickers reload.
    /// Counts those changes, so a chat that was hidden when one was posted lists again when it shows.
    package nonisolated let modelChanges = RevisionSignal()

    package struct LaunchOptions: Sendable {
        package typealias Mode = PiProcessMode

        package var mode: Mode
        package var cwd: URL
        package var arguments: [String] = []
        package var environment: [String: String] = [:]
        package var fileAccess = PiFileAccessSettings()
        package var workspaceScope: AgentSettings.WorkspaceScope?
        package var profile: PiExecutionProfile = .interactive
        package var privateSystemPrompt: String?
        package var privateAppendedSystemPrompt: String?

        package init(
            mode: Mode,
            cwd: URL,
            arguments: [String] = [],
            environment: [String: String] = [:],
            fileAccess: PiFileAccessSettings = PiFileAccessSettings(),
            workspaceScope: AgentSettings.WorkspaceScope? = nil,
            profile: PiExecutionProfile = .interactive,
            privateSystemPrompt: String? = nil,
            privateAppendedSystemPrompt: String? = nil
        ) {
            self.mode = mode
            self.cwd = cwd
            self.arguments = arguments
            self.environment = environment
            self.fileAccess = fileAccess
            self.workspaceScope = workspaceScope
            self.profile = profile
            self.privateSystemPrompt = privateSystemPrompt
            self.privateAppendedSystemPrompt = privateAppendedSystemPrompt
        }

    }

    package struct AccountStatus: Equatable, Sendable {
        package let isAuthenticated: Bool

        package init(isAuthenticated: Bool) {
            self.isAuthenticated = isAuthenticated
        }
    }

    /// Answers the chat extension's approval and reviewer-model requests.
    package typealias ChatBridge = PiRPCConnection.Bridge
    package typealias Launcher = @Sendable (LaunchOptions, URL) throws -> any AgentTransport
    package typealias TokenResolver = @Sendable (ProviderAccount, _ forceRefresh: Bool) async throws -> String
    /// Native-only provenance: overwritten at RPC ingress, never trusted from a Pi payload.
    package nonisolated static let traceGenerationKey = "_dahlia_otel_generation"

    package nonisolated let resources: ResourceLocator
    package nonisolated let learning: HermesLearning
    package nonisolated let directory: ProviderAccountDirectory
    package nonisolated let preferences: PreferencesAccess
    let agentLocator: PiAgentDirectoryLocator
    package nonisolated let recordingActivity: any RecordingActivityObserving
    package nonisolated let contextStore: PiRuntimeContextStore
    let configurationReadiness: @Sendable () async -> Bool
    let resourceURL: @Sendable (String) throws -> URL
    let presetSkillURLs: @Sendable () -> [URL]
    let removeSecrets: @Sendable () -> Void
    let launcher: Launcher
    let collector: any PiRuntimeTracing
    let prepareTelemetry: @Sendable (LaunchOptions) async -> PiRuntimeTraceLaunch?
    let allowsBackgroundActivity: @Sendable (LaunchOptions) async -> Bool
    let tokenResolver: TokenResolver
    let modelChoices: @Sendable () -> [String: Bool]
    let gatewayWorkspaces: @Sendable () -> [AgentMCPProvider]
    let processManager: PiRuntimeManager
    var cachedModels: [AIModel]?
    var modelLoad: (task: Task<[AIModel], any Error>, waiters: Int)?
    var modelGeneration = 0
    /// The background listing of the Unity AI Gateways in this activation (see `refreshGateways`).
    var gatewayRefresh: Task<Void, Never>?
    /// Each gateway's listing in flight, by provider ID. Every caller joins it, and only the listing still
    /// registered here saves its answer: an activation or sign-in drops the registration, so an older answer that lands
    /// after a newer listing started is discarded.
    var gatewayListings: [String: Task<[JSONValue], any Error>] = [:]
    var gatewayReauthentications: [String: [Task<Void, any Error>]] = [:]
    var isShuttingDown = false
    var providerChangesHandler: (@Sendable () async -> Void)?

    package func observeProviderChanges(_ handler: @escaping @Sendable () async -> Void) { providerChangesHandler = handler }

    package init(
        adapters: PiRuntimeAdapters,
        resources: ResourceLocator = .unavailable,
        directory: ProviderAccountDirectory,
        agentLocator: PiAgentDirectoryLocator = PiAgentDirectoryLocator(),
        preferences: PreferencesAccess = PreferencesAccess(),
        contextStore: PiRuntimeContextStore = PiRuntimeContextStore(),
        configurationReadiness: (@Sendable () async -> Bool)? = nil,
        tokenResolver: @escaping TokenResolver,
        modelChoices: (@Sendable () -> [String: Bool])? = nil,
        gatewayWorkspaces: (@Sendable () -> [AgentMCPProvider])? = nil
    ) {
        self.resources = resources
        self.learning = HermesLearning(resources: resources)
        self.agentLocator = agentLocator
        self.directory = directory
        self.preferences = preferences
        self.contextStore = contextStore
        self.recordingActivity = contextStore.recordingActivity
        self.configurationReadiness = configurationReadiness ?? {
            do {
                try await contextStore.waitUntilActive()
                return true
            } catch {
                return false
            }
        }
        launcher = adapters.launcher
        collector = adapters.tracing
        processManager = PiRuntimeManager { secret in await adapters.tracing.revoke(secret) }
        prepareTelemetry = adapters.prepareTracing
        allowsBackgroundActivity = adapters.allowsBackgroundActivity
        resourceURL = adapters.resourceURL
        presetSkillURLs = adapters.presetSkillURLs
        removeSecrets = adapters.removeSecrets
        self.tokenResolver = tokenResolver
        self.modelChoices = modelChoices ?? { AgentModelSettings.choices(defaults: preferences) }
        self
            .gatewayWorkspaces = gatewayWorkspaces ??
            { AgentMCPSettings.load(defaults: preferences).providers.filter { !$0.isAccount(in: directory) } }
    }

    func requireBackgroundActivityAllowed(_ options: LaunchOptions) async throws {
        let allowed = await allowsBackgroundActivity(options)
        try Task.checkCancellation()
        guard !isShuttingDown, allowed else { throw CancellationError() }
        // Settings may suspend. Recheck recording immediately before admitting background work.
        if options.profile == .review || options.profile == .intake {
            guard !recordingActivity.current.isActive else { throw CancellationError() }
        }
    }

    // MARK: Lifecycle

    /// Starts a Pi process. The caller owns it and must call `close(_:)`.
    package func connect(
        _ options: LaunchOptions,
        chatBridge: ChatBridge? = nil
    ) async throws -> PiRPCConnection {
        try await processManager.connect {
            try await self.connectAttempt(options, chatBridge: chatBridge)
        }
    }

    func connectAttempt(
        _ options: LaunchOptions,
        chatBridge: ChatBridge?
    ) async throws -> PiRPCConnection? {
        guard !isShuttingDown else { throw CancellationError() }
        try await requireBackgroundActivityAllowed(options)
        try await contextStore.waitUntilActive()
        let configuration = contextStore.configuration
        let agentURL = try agentLocator.agentURL()
        let providers = configuration.providers
        let contextStore = contextStore
        // Chat and summary processes export their runs to the OTel collector, which forwards them to the destination.
        let telemetry = [.chat, .summary].contains(options.mode)
            ? await prepareTelemetry(options) : nil
        let prompts: PiPromptFiles
        var pendingPrompts: PiPromptFiles?
        let transport: any AgentTransport
        do {
            try await requireBackgroundActivityAllowed(options)
            // No suspension from this check until the connection owns the files in the registry.
            guard !isShuttingDown else { throw CancellationError() }
            try Task.checkCancellation()
            prompts = try PiPromptFiles(system: options.privateSystemPrompt, appending: options.privateAppendedSystemPrompt)
            pendingPrompts = prompts
            var launchOptions = options
            if recordingActivity.current.isActive { launchOptions.environment["PI_SESSION_SLIM_DAYS"] = "0" }
            launchOptions.arguments += prompts.arguments
            launchOptions.privateSystemPrompt = nil
            launchOptions.privateAppendedSystemPrompt = nil
            if let telemetry {
                launchOptions.environment.merge(telemetry.environment) { $1 }
                launchOptions.arguments += try ["-e", resourceURL("pi-otel-exporter/index.js").path]
            }
            transport = try launcher(launchOptions, agentURL)
        } catch {
            pendingPrompts?.remove()
            if let telemetry { await collector.revoke(telemetry.secret) }
            throw error
        }
        let collector = collector
        let resuming = Self.resumesSession(options)
        let resumeReady = OSAllocatedUnfairLock(initialState: !resuming)
        let authentication = authenticationHandler(providers: providers)
        let session: PiBridgeRegistry.Handler = { method, payload in
            await Self.localSessionContext(
                method.rawValue, payload: payload, ready: resumeReady, bridge: chatBridge,
                collector: collector, generation: telemetry?.generation
            )
        }
        var handlers: [PiBridgeMethod.Domain: PiBridgeRegistry.Handler] = [.authentication: authentication, .session: session]
        if let chatBridge {
            for domain: PiBridgeMethod.Domain in [.conversation, .learning, .orchestration, .agents, .calendar, .settings] {
                handlers[domain] = { method, payload in try await chatBridge(method.rawValue, payload) }
            }
        }
        let registry = PiBridgeRegistry(handlers: handlers)
        let connection = PiRPCConnection(transport: transport) { method, payload in
            try await registry.handle(method, Self.scopedTracePayload(payload, generation: telemetry?.generation))
        }
        do {
            try await processManager.admit(connection, mode: options.mode, prompts: prompts, telemetrySecret: telemetry?.secret)
        } catch {
            prompts.remove()
            await connection.close()
            if let telemetry { await collector.revoke(telemetry.secret) }
            throw error
        }
        await connection.start()
        do {
            // RPC commands are handled only after Pi has loaded models.json and initialized its session.
            _ = try await connection.request("get_state", timeout: Self.controlTimeout)
            try await Self.restoreSessionIfNeeded(connection, needed: resuming, ready: resumeReady)
            try await contextStore.waitUntilActive()
            try Task.checkCancellation()
        } catch {
            await close(connection)
            throw error
        }
        guard contextStore.configuration.generation == configuration.generation else {
            await close(connection)
            return nil
        }
        return connection
    }

    package func hasCurrentChatTracing(_ connection: PiRPCConnection) async -> Bool {
        await processManager.hasCurrentTracing(connection) { [collector] secret in
            await collector.isCurrentChatLaunch(secret: secret)
        }
    }

    static func localSessionContext(
        _ method: String,
        payload: JSONValue,
        ready: OSAllocatedUnfairLock<Bool>,
        bridge: ChatBridge?,
        collector: any PiRuntimeTracing,
        generation: UUID?
    ) async -> JSONValue {
        if method == "sessionSlimReady" {
            ready.withLock { $0 = payload.objectValue?["success"]?.boolValue == true }
            return .null
        }
        return await telemetryContext(bridge, payload: payload, collector: collector, generation: generation)
    }

    static func resumesSession(_ options: LaunchOptions) -> Bool {
        options.mode == .chat && options.arguments.contains("--session")
    }

    static func restoreSessionIfNeeded(_ connection: PiRPCConnection, needed: Bool, ready: OSAllocatedUnfairLock<Bool>) async throws {
        if needed {
            _ = try await connection.request("prompt", ["message": .string("/session-slim reload")], timeout: controlTimeout)
        }
        guard ready.withLock({ $0 }) else { throw PiRuntimeError.rpcError(code: nil, message: L10n.chatResumeFailed) }
    }

    static func scopedTracePayload(_ payload: JSONValue, generation: UUID?) -> JSONValue {
        guard var object = payload.objectValue else { return payload }
        object[traceGenerationKey] = generation.map { .string($0.uuidString) }
        return .object(object)
    }

    static func telemetryContext(
        _ bridge: ChatBridge?, payload: JSONValue, collector: any PiRuntimeTracing, generation: UUID?
    ) async -> JSONValue {
        // Observation must not become a turn failure when a profile does not provide trace context.
        guard let bridge else { return .null }
        do {
            let result = try await bridge("otel_context", payload)
            guard let generation, await collector.isCurrentTraceGeneration(generation) else { return .null }
            return result
        } catch {
            return .null
        }
    }

    package func close(_ connection: PiRPCConnection) async {
        await processManager.close(connection)
    }

    /// Applies an account change. Interrupting closes every running Pi process, including chat.
    package func reloadConfiguration(
        applyingContext: (@Sendable () async throws -> Void)? = nil,
        interruptActiveOperations: Bool = false
    ) async throws {
        guard !isShuttingDown else { throw CancellationError() }
        if interruptActiveOperations {
            await cancelGatewayReauthentications()
            await processManager.closeAll()
        }
        try await applyingContext?()
        // An activated account lists its gateways again.
        gatewayRefresh = nil
        gatewayListings.removeAll()
        invalidateModels()
    }

    package func shutdown() async {
        isShuttingDown = true
        await cancelGatewayReauthentications()
        await processManager.shutdown()
    }

    /// Throws until the app's account has written Pi's configuration.
    package func requireConfigured() async throws {
        guard await configurationReadiness() else { throw AIConfigurationError.accountNotReady }
        try await contextStore.waitUntilActive()
    }

    package nonisolated var isConfigured: Bool {
        contextStore.isConfigured
    }

    private func authenticationHandler(providers: [String: ProviderAccount]) -> PiBridgeRegistry.Handler {
        let contextStore = contextStore
        let tokenResolver = tokenResolver
        let directory = directory
        return { _, payload in
            do {
                // The extension names the provider it needs; only this account's bridged providers get a token.
                let current = contextStore.configuration
                guard let providerID = payload.objectValue?["provider"]?.stringValue,
                      let account = providers[providerID],
                      current.providers[providerID] == account,
                      directory.accounts.contains(account)
                else { throw AIConfigurationError.databricksProfileRequired }
                let token = try await tokenResolver(account, false)
                let latest = contextStore.configuration
                guard latest.providers[providerID] == account,
                      directory.accounts.contains(account)
                else { throw AIConfigurationError.databricksProfileRequired }
                return .string(token)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                // Keep authentication failures distinct so callers can defer work and report a sanitized category.
                throw PiRuntimeError.providerAuthenticationFailed(error.localizedDescription)
            }
        }
    }

}
