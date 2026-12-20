import DahliaDomain
import DahliaFoundation
import DahliaProviderAccounts
import Foundation
import os

package extension PiRuntimeService {

    // MARK: Subscription sign-in (Local Account only)

    /// Ask Pi's resource loader, so validation, package filters, and name collisions match a new chat.
    func skills() async throws -> [ChatSlashCommand] {
        let cwd = try agentLocator.agentURL()
        let arguments = ["--no-session", "--no-tools"] + presetSkillURLs().flatMap { ["--skill", $0.path] }
        let connection = try await connect(.init(mode: .skills, cwd: cwd, arguments: arguments))
        let result = await Result {
            try await connection.request("get_commands", timeout: Self.controlTimeout)
        }
        await close(connection)
        guard let commands = try result.get().objectValue?["commands"] else {
            throw PiRuntimeError.invalidProtocolResponse
        }
        return try JSONDecoder().decode([ChatSlashCommand].self, from: JSONEncoder().encode(commands))
            .filter { $0.source == "skill" }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Signed in when Pi lists a model of that subscription; shares the cached or in-flight listing.
    func accountStatus(for subscription: PiSubscription) async throws -> AccountStatus {
        try await AccountStatus(isAuthenticated: !subscriptionModels(for: subscription).isEmpty)
    }

    /// Runs Pi's own OAuth flow. Cancelling the task closes Pi and its localhost callback server.
    func signIn(_ subscription: PiSubscription, openURL: @escaping @Sendable (URL) async -> Bool) async throws {
        try await login(
            command: "/dahlia-login \(subscription.rawValue)",
            notificationPrefix: "dahlia:",
            environment: ["DAHLIA_PI_DEVICE_ID": agentLocator.deviceID()],
            openURL: openURL
        )
        await credentialsDidChange()
    }

    func signOut(_ subscription: PiSubscription) async throws {
        try await logout(providerID: subscription.rawValue)
        await credentialsDidChange()
    }

    /// Repairs only a registered Gateway; subscription sign-ins stay in Providers settings.
    func reauthenticateProvider(_ providerID: String, openURL: @escaping @Sendable (URL) async -> Bool) async throws -> Bool {
        if let account = contextStore.configuration.providers[providerID], directory.accounts.contains(account) {
            _ = try await tokenResolver(account, true)
            try Task.checkCancellation()
            guard contextStore.configuration.providers[providerID] == account, directory.accounts.contains(account) else {
                throw CancellationError()
            }
            await credentialsDidChange()
            return true
        }
        guard let gateway = gatewayWorkspaces().first(where: { $0.id == providerID }) else { return false }
        let task = Task { try await signIn(gateway, openURL: openURL) }
        gatewayReauthentications[providerID, default: []].append(task)
        defer {
            gatewayReauthentications[providerID]?.removeAll { $0 == task }
            if gatewayReauthentications[providerID]?.isEmpty == true { gatewayReauthentications[providerID] = nil }
        }
        return try await withTaskCancellationHandler {
            try await task.value
            try Task.checkCancellation()
            guard gatewayReauthentications[providerID]?.contains(task) == true, gatewayWorkspaces().contains(gateway) else {
                throw CancellationError()
            }
            return true
        } onCancel: { task.cancel() }
    }

    func cancelGatewayReauthentications(providerID: String? = nil) async {
        let tasks: [Task<Void, any Error>]
        if let providerID {
            tasks = gatewayReauthentications.removeValue(forKey: providerID) ?? []
        } else {
            tasks = gatewayReauthentications.values.flatMap(\.self)
            gatewayReauthentications.removeAll()
        }
        tasks.forEach { $0.cancel() }
        for task in tasks {
            _ = await task.result
        }
    }

    // MARK: MCP sign-in

    /// Signs in to a Unity AI Gateway with the extension's `/databricks-login`; Pi keeps the credential in the account's
    /// `auth.json`. Chats reopen after their active turns finish to use the changed credential.
    func signIn(
        _ mcpProvider: AgentMCPProvider,
        openURL: @escaping @Sendable (URL) async -> Bool
    ) async throws {
        try await login(
            command: "/databricks-login \(mcpProvider.workspaceURL.absoluteString)",
            notificationPrefix: "databricks:",
            environment: [:],
            openURL: openURL
        )
        await credentialsDidChange()
        // The workspace's models become available.
        gatewayRefresh = nil
        gatewayListings[mcpProvider.id] = nil
        invalidateModels()
    }

    /// Signs the user in to the connection behind an MCP service (GitHub behind `system.ai.github`, for example), which
    /// the gateway needs before it serves the service's tools. Chats reopen after their active turns finish.
    func signInToService(
        _ service: String,
        of mcpProvider: AgentMCPProvider,
        openURL: @escaping @Sendable (URL) async -> Bool
    ) async throws {
        try await login(
            command: "/databricks-connection-login \(mcpProvider.workspaceURL.absoluteString) \(service)",
            notificationPrefix: "databricks:connection_",
            environment: [:],
            openURL: openURL
        )
        await credentialsDidChange()
    }

    /// Removes what Pi and the user kept signed in for an account that signs out: its `auth.json` and its secret
    /// environment variables. Its other files, such as chats, stay.
    func removeCredentials() async {
        await cancelGatewayReauthentications()
        await processManager.closeAll()
        if let url = try? agentLocator.agentURL().appending(path: "auth.json") {
            try? FileManager.default.removeItem(at: url)
        }
        removeSecrets()
    }

    /// Pi removes a credential without its provider registered, so the generic sign-out serves MCP sign-ins too.
    /// Chats reopen after their active turns finish, even if the sign-out fails.
    func signOut(_ mcpProvider: AgentMCPProvider) async throws {
        await cancelGatewayReauthentications(providerID: mcpProvider.id)
        do {
            try await logout(providerID: mcpProvider.id)
        } catch {
            await credentialsDidChange()
            invalidateModels()
            throw error
        }
        await credentialsDidChange()
        invalidateModels()
    }

    /// The visible Unity AI Gateway MCP services and descriptions. Pi lists them, so the token stays in Pi.
    func mcpServices(
        _ mcpProvider: AgentMCPProvider,
        enabledServices: [String] = []
    ) async throws -> [AgentMCPService] {
        let enabled = enabledServices.isEmpty ? "" : " --enabled \(enabledServices.joined(separator: ","))"
        return try await listing(
            command: "/databricks-mcp-services \(mcpProvider.listingArguments(in: directory))\(enabled)",
            notification: "databricks:mcp_services"
        )
    }

    /// The Unity AI Gateway model services the sign-in can see, as Unity Catalog lists them. Pi lists them, so the
    /// token stays in Pi.
    func modelServices(_ mcpProvider: AgentMCPProvider) async throws -> [JSONValue] {
        try await listing(
            command: "/databricks-model-services \(mcpProvider.listingArguments(in: directory))",
            notification: "databricks:model_services"
        )
    }

    /// Runs a listing command and follows its notifications: `<name> <JSON>`, `<name>_sign_in_required`, or
    /// `<name>_failed <message>`.
    internal func listing<Value: Decodable & Sendable>(
        command: String,
        notification name: String
    ) async throws -> Value {
        let cwd = try agentLocator.agentURL()
        let connection = try await connect(.init(mode: .control, cwd: cwd, arguments: ["--no-session", "--no-tools"]))
        let result = await Result {
            // The extension stops listing after 60 seconds.
            try await PiRPCConnection.withTimeout(.seconds(70)) {
                let request = Task { try? await connection.request("prompt", ["message": .string(command)]) }
                defer { request.cancel() }
                for try await event in connection.events {
                    guard let message = Self.notification(event) else { continue }
                    if message.hasPrefix("\(name) ") {
                        return try JSONDecoder().decode(Value.self, from: Data(message.dropFirst(name.count + 1).utf8))
                    } else if message == "\(name)_sign_in_required" {
                        throw PiRuntimeError.notLoggedIn
                    } else if message.hasPrefix("\(name)_failed") {
                        throw PiRuntimeError.rpcError(
                            code: nil,
                            message: String(message.dropFirst("\(name)_failed".count)).trimmingCharacters(in: .whitespaces)
                        )
                    }
                }
                // The stream ends without an answer when Pi exits; only a cancelled caller stops quietly.
                try Task.checkCancellation()
                throw PiRuntimeError.processExited(nil)
            }
        }
        await close(connection)
        return try result.get()
    }

    /// Pi provider IDs with a stored credential in the account's `auth.json`. Only the keys are read.
    func signedInProviderIDs() throws -> Set<String> {
        let url = try agentLocator.agentURL().appending(path: "auth.json")
        guard let data = FileManager.default.contents(atPath: url.path) else { return [] }
        return Set(((try? JSONDecoder().decode(JSONValue.self, from: data))?.objectValue ?? [:]).keys)
    }

    /// Runs a sign-in command and follows its notifications: `<prefix>auth_url <url>`, then `<prefix>login_succeeded`
    /// or `<prefix>login_failed <message>`.
    internal func login(
        command: String,
        notificationPrefix prefix: String,
        environment: [String: String],
        openURL: @escaping @Sendable (URL) async -> Bool
    ) async throws {
        let cwd = try agentLocator.agentURL()
        let connection = try await connect(
            .init(mode: .control, cwd: cwd, arguments: ["--no-session", "--no-tools"], environment: environment)
        )
        let result = await Result {
            try await PiRPCConnection.withTimeout(Self.loginTimeout) {
                let request = Task { try? await connection.request("prompt", ["message": .string(command)]) }
                defer { request.cancel() }
                for try await event in connection.events {
                    guard let message = Self.notification(event) else { continue }
                    if message.hasPrefix("\(prefix)auth_url ") {
                        guard let url = URL(string: String(message.dropFirst("\(prefix)auth_url ".count))),
                              url.scheme?.lowercased() == "https", url.host != nil
                        else { throw PiRuntimeError.invalidProtocolResponse }
                        try Task.checkCancellation()
                        guard await openURL(url) else { throw PiRuntimeError.loginPageCouldNotOpen }
                    } else if message == "\(prefix)login_succeeded" {
                        return
                    } else if message.hasPrefix("\(prefix)login_failed") {
                        throw PiRuntimeError.loginFailed(String(message.dropFirst("\(prefix)login_failed".count)).nilIfBlank)
                    }
                }
                // The stream ends without an answer when Pi exits; only a cancelled caller stops quietly.
                try Task.checkCancellation()
                throw PiRuntimeError.processExited(nil)
            }
        }
        await close(connection)
        try result.get()
    }

    internal func logout(providerID: String) async throws {
        let cwd = try agentLocator.agentURL()
        let connection = try await connect(.init(mode: .control, cwd: cwd, arguments: ["--no-session", "--no-tools"]))
        let result = await Result {
            try await connection.request("prompt", ["message": .string("/dahlia-logout \(providerID)")], timeout: Self.controlTimeout)
        }
        await close(connection)
        _ = try result.get()
    }

    /// Running turns and summaries finish; idle chats reopen for their next turn, and model pickers reload.
    internal func credentialsDidChange() async {
        invalidateModels()
        await providerChangesHandler?()
    }

    nonisolated static func notification(_ event: JSONValue) -> String? {
        guard let object = event.objectValue,
              object["type"]?.stringValue == "extension_ui_request",
              object["method"]?.stringValue == "notify" else { return nil }
        return object["message"]?.stringValue
    }

}

extension Result where Failure == any Error {
    init(catching body: () async throws -> Success) async {
        do { self = try await .success(body()) } catch { self = .failure(error) }
    }
}
