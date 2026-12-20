import DahliaAI
import DahliaDomain
import DahliaFoundation
import DahliaProviderAccounts
import DahliaUI
import Foundation

extension PiRuntimeService {
    init(
        resources: ResourceLocator = .application,
        directory: ProviderAccountDirectory? = nil,
        agentLocator: PiAgentDirectoryLocator = PiAgentDirectoryLocator(),
        preferences: PreferencesAccess = PreferencesAccess(),
        contextStore: PiRuntimeContextStore = PiRuntimeContextStore(),
        configurationReadiness: (@Sendable () async -> Bool)? = nil,
        launcher: Launcher? = nil,
        collector: OTelCollector = .shared,
        prepareTelemetry: (@Sendable (LaunchOptions) async -> OTelCollector.PiLaunch?)? = nil,
        tokenResolver: TokenResolver? = nil,
        allowsBackgroundActivity: (@Sendable (LaunchOptions) async -> Bool)? = nil,
        oauth: DatabricksOAuthService = .browser(),
        modelChoices: (@Sendable () -> [String: Bool])? = nil,
        gatewayWorkspaces: (@Sendable () -> [AgentMCPProvider])? = nil
    ) {
        let directory = directory ?? oauth.directory
        let resolveToken: TokenResolver = tokenResolver ?? { try await Self.resolveToken($0, forceRefresh: $1, oauth: oauth) }
        self.init(
            adapters: PiRuntimeAdapters(
                launcher: launcher ?? { options, agentURL in
                    try Self.launchPi(
                        options,
                        agentURL: agentURL,
                        defaults: preferences,
                        directory: directory,
                        resources: resources
                    )
                },
                tracing: collector,
                prepareTracing: prepareTelemetry ?? { options in
                    await collector.piLaunch(
                        mode: options.mode.rawValue, profile: options.profile.rawValue,
                        managedPi: PiBundle.usesManagedPi(defaults: preferences)
                    )
                },
                allowsBackgroundActivity: allowsBackgroundActivity ?? { options in
                    AgentLearningRuntimePolicy.permitsBackgroundActivity(options, defaults: preferences)
                },
                resourceURL: { try PiBundle.resourceURL($0, resources: resources) },
                presetSkillURLs: { PiBundle.presetSkillURLs(resources: resources) },
                removeSecrets: { PiLaunchSettings.removeSecrets(accountKey: AppAccount.key, defaults: preferences) }
            ),
            resources: resources, directory: directory, agentLocator: agentLocator, preferences: preferences, contextStore: contextStore,
            configurationReadiness: configurationReadiness, tokenResolver: resolveToken,
            modelChoices: modelChoices, gatewayWorkspaces: gatewayWorkspaces
        )
    }

    nonisolated static func resolveToken(
        _ account: ProviderAccount, forceRefresh: Bool = false, oauth: DatabricksOAuthService = .browser()
    ) async throws -> String {
        switch account {
        case .google: throw AIConfigurationError.accountNotReady
        case let .databricks(connectionID):
            try await oauth.accessToken(connectionID: connectionID, forceRefresh: forceRefresh)
        }
    }

    func observeProviderChanges(using chat: ChatSessionEngine) {
        observeProviderChanges { [weak chat] in await chat?.providerAccountsDidChange() }
    }

    nonisolated static func launchPi(
        _ options: LaunchOptions,
        agentURL: URL,
        defaults: PreferencesAccess,
        directory: ProviderAccountDirectory,
        resources: ResourceLocator = .application
    ) throws -> any AgentTransport {
        let executableURL = try PiBundle.executableURL(defaults: defaults)
        let environment = try launchEnvironment(
            options, agentURL: agentURL, executableURL: executableURL,
            launch: PiLaunchSettings.load(defaults: defaults), directory: directory, resources: resources
        )
        let arguments = try [
            "--mode", "rpc",
            "--no-extensions", "-e", PiBundle.resourceURL("dahlia.ts", resources: resources).path,
            "--no-skills", "--no-prompt-templates", "--no-themes", "--no-approve",
        ] + (options.environment["DAHLIA_PI_AGENT_HOME"] == nil ? ["--no-context-files"] : []) + options.arguments
        let command = PiBundle.processCommand(executableURL, arguments, environment: environment)
        return try AgentProcessTransport(
            executableURL: command.executable,
            arguments: command.arguments,
            environment: command.environment,
            currentDirectoryURL: options.cwd
        )
    }

    /// Assemble and validate one environment snapshot immediately before starting the process.
    nonisolated static func launchEnvironment(
        _ options: LaunchOptions,
        agentURL: URL,
        executableURL: URL,
        launch: PiLaunchSettings,
        directory: ProviderAccountDirectory = ProviderAccountDirectory(),
        resources: ResourceLocator = .application,
        secret: (String) -> String? = { KeychainService.load(key: $0) },
        autoReviewEntryURL: (() throws -> URL)? = nil
    ) throws -> [String: String] {
        // Provider keys in Dahlia's own environment must not override the account's sign-in or reach model-run commands.
        var environment = ProcessInfo.processInfo.environment.filter { key, _ in
            !key.hasSuffix("_API_KEY") && !key.hasSuffix("_AUTH_TOKEN") && !key.hasSuffix("_OAUTH_TOKEN") && !key.hasPrefix("PI_")
        }
        // The user's variables for this account come before what Dahlia sets, which overrides them.
        environment.merge(launch.resolvedEnvironment(secret: secret)) { $1 }
        environment["PATH"] = CommandLineToolLocator.searchPath(for: executableURL, environment: environment)
        environment["PI_CODING_AGENT_DIR"] = agentURL.path
        environment["PI_OFFLINE"] = "1"
        environment["PI_SKIP_VERSION_CHECK"] = "1"
        environment["PI_TELEMETRY"] = "0"
        environment["DAHLIA_PI_MODE"] = options.mode.rawValue
        environment["DAHLIA_PI_AUTO_REVIEW"] = try? (autoReviewEntryURL ?? { try AgentAutoReviewSettings.entryURL(resources: resources) })().path
        environment["DAHLIA_PI_BRIDGED_PROVIDERS"] = PiProviderConfiguration.bridgedProviderIDs(in: directory).joined(separator: ",")
        if options.environment["OTEL_EXPORTER_OTLP_ENDPOINT"] != nil {
            // pi-otel-exporter must reach only the OTel collector: inherited or user OTel settings, such as a
            // per-signal endpoint that wins over the base one, and a stray parent trace are dropped.
            environment = environment.filter { key, _ in !key.hasPrefix("OTEL_") && key != "TRACEPARENT" && key != "TRACESTATE" }
        }
        environment.merge(options.environment) { $1 }
        environment["DAHLIA_PI_PROFILE"] = options.profile.rawValue
        try PiSandbox.validateSkillsSearchPath(agentURL: agentURL, searchPath: environment["PATH"] ?? "", cwd: options.cwd)
        if options.mode == .chat {
            let searchPath = environment["PATH"] ?? ""
            guard !PiWorkingDirectory.holdsCommands(options.cwd, searchPath: searchPath, cwd: options.cwd),
                  try !(PiFileAccessSettings.overlapsShellStartupFiles(
                      PiSandbox.realPath(options.cwd),
                      isDirectory: true,
                      environment: environment,
                      cwd: options.cwd
                  ))
            else {
                throw PiRuntimeError.launchFailed(L10n.agentWorkingDirectoryNotAllowed)
            }
            environment["DAHLIA_PI_SANDBOX"] = try String(decoding: JSONEncoder().encode(
                PiSandbox.command(
                    resources: resources,
                    cwd: options.cwd, agentURL: agentURL, piExecutableURL: executableURL,
                    fileAccess: options.fileAccess, workspaceScope: options.workspaceScope, profile: options.profile,
                    agentHomesURL: options.environment["DAHLIA_PI_AGENT_HOMES"].map { URL(fileURLWithPath: $0) }
                        ?? PiAgentDirectoryLocator().agentsURL,
                    agentHomeURL: options.environment["DAHLIA_PI_AGENT_HOME"].map { URL(fileURLWithPath: $0) },
                    searchPath: searchPath, environment: environment
                )
            ), as: UTF8.self)
            environment["DAHLIA_PI_SANDBOX_HIDDEN_ENV"] = try String(
                // The collector secret authorizes telemetry, so commands the model runs never see it.
                decoding: JSONEncoder().encode(launch.variables.filter(\.isSecret).map(\.name)
                    + (environment["OTEL_EXPORTER_OTLP_HEADERS"] == nil ? [] : ["OTEL_EXPORTER_OTLP_HEADERS"])),
                as: UTF8.self
            )
            environment["DAHLIA_PI_SANDBOX_TMPDIR"] = PiSandbox.temporaryDirectory.path
            environment["TMPDIR"] = PiSandbox.piTemporaryDirectory.path
            if options.profile == .interactive, !(environment["DAHLIA_PI_WEB_ACCESS"] ?? "").isEmpty {
                guard let node = CommandLineToolLocator.executableURL(named: "node", environment: environment) else {
                    throw PiRuntimeError.launchFailed(L10n.webAccessNodeRequired)
                }
                environment["DAHLIA_PI_WEB_NODE"] = PiSandbox.realPath(node)
                environment["DAHLIA_PI_WEB_SANDBOX"] = try String(decoding: JSONEncoder().encode(
                    PiSandbox.webCommand(resources: resources, agentURL: agentURL, nodeExecutableURL: node)
                ), as: UTF8.self)
            }
        }
        return environment
    }

}

extension OTelCollector: PiRuntimeTracing {}
