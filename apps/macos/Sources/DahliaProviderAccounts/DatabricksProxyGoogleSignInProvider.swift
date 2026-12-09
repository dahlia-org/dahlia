import DahliaDomain
import DahliaFoundation
import Foundation

/// Routes Google Calendar reads through the provider the user chose for Google (`GoogleCalendarProvider`):
/// a Databricks connection's Unity Catalog proxy, or the direct Google OAuth adapter. The Google grant lives in Databricks and is the source of
/// truth: Dahlia restores
/// whenever the proxy answers, unless the user disconnected.
@MainActor
package final class DatabricksProxyGoogleSignInProvider: GoogleSignInProviding {
    package static let connectionName = "system_ai_agent_google_calendar"
    private let configuredProvider: GoogleCalendarProvider?
    private var selectedProvider: GoogleCalendarProvider { configuredProvider ?? GoogleCalendarProvider.current(
        defaults: userDefaults,
        directory: oauth.directory
    ) }

    /// Set per connection by Disconnect and cleared by Connect. The grant is shared with other Databricks agents,
    /// so Disconnect stops Dahlia's use without revoking it; a re-added workspace (new id) restores again.
    package static func disconnectedKey(for connection: DatabricksConnection) -> String {
        "googleCalendarDatabricksProxyDisconnected.\(connection.id.uuidString)"
    }

    private let directOverride: (any GoogleSignInProviding)?
    private let directProviderFactory: @MainActor (GoogleProviderAccount) -> any GoogleSignInProviding
    private var direct: (any GoogleSignInProviding)? {
        if let directOverride { return directOverride }
        guard let id = selectedProvider.googleAccountID,
              let account = oauth.directory.googleConnections().first(where: { $0.id == id }) else { return nil }
        return directProviderFactory(account)
    }

    private var registeredSessionObserver: MainActorNotificationObservation<GoogleProviderAccountSessionChange>?
    private var routeChangeObserver: MainActorNotificationObservation<GoogleCalendarRouteChanged>?
    private var observedRoute: String?
    private var routeRevision: UInt64 = 0
    private var connectTasks: [UUID: Task<GoogleSession, Error>] = [:]
    private let oauth: DatabricksOAuthService
    private let connectionLookup: @MainActor (UUID) -> DatabricksConnection?
    private let apiClient: any GoogleCalendarAPIClientProviding
    private let userDefaults: PreferencesAccess
    private var connectionObserver: GoogleAuthSessionObserver?
    private var directObserver: GoogleAuthSessionObserver?
    package let sessionDidChangeNotification = Notification.Name("RoutedGoogleSession.\(UUID())")

    package init(
        provider: GoogleCalendarProvider? = nil,
        direct: (any GoogleSignInProviding)? = nil,
        directProviderFactory: @escaping @MainActor (GoogleProviderAccount) -> any GoogleSignInProviding,
        oauth: DatabricksOAuthService,
        connectionLookup: @escaping @MainActor (UUID) -> DatabricksConnection?,
        apiClient: any GoogleCalendarAPIClientProviding = GoogleCalendarAPIClient(),
        userDefaults: PreferencesAccess,
        connectionChangeNotification: Notification.Name = .databricksConnectionDidChange
    ) {
        self.configuredProvider = provider
        self.directOverride = direct
        self.directProviderFactory = directProviderFactory
        self.oauth = oauth
        self.connectionLookup = connectionLookup
        self.apiClient = apiClient
        self.userDefaults = userDefaults
        observedRoute = userDefaults.string(for: PreferenceKey(GoogleCalendarProvider.userDefaultsKey))
        routeChangeObserver = MainActorNotificationObservation(message: GoogleCalendarRouteChanged.self) { [weak self] _ in
            guard let self, configuredProvider == nil else { return }
            let current = userDefaults.string(for: PreferenceKey(GoogleCalendarProvider.userDefaultsKey))
            guard current != observedRoute else { return }
            observedRoute = current
            routeRevision &+= 1
            for task in connectTasks.values {
                task.cancel()
            }
        }
        if let direct {
            directObserver = GoogleAuthSessionObserver(notificationName: direct.sessionDidChangeNotification) { [weak self] _ in
                guard let self, !isProxyActive else { return }
                NotificationCenter.default.post(name: sessionDidChangeNotification, object: nil)
            }
        }
        registeredSessionObserver = MainActorNotificationObservation(message: GoogleProviderAccountSessionChange.self) { [weak self] change in
            guard let self,
                  selectedProvider.googleAccountID == change.accountID else { return }
            NotificationCenter.default.post(name: sessionDidChangeNotification, object: nil)
        }
        // Provider credentials are independent: a direct Google sign-out must not disconnect a selected proxy.
        connectionObserver = GoogleAuthSessionObserver(notificationName: connectionChangeNotification) { [weak self] _ in
            guard let self else { return }
            NotificationCenter.default.post(name: sessionDidChangeNotification, object: nil)
        }
    }

    /// Only the /api/2.0 proxy route exists; /api/2.1 returns ENDPOINT_NOT_FOUND (verified 2026-11-05).
    package static func proxyBaseURL(for connection: DatabricksConnection) -> URL {
        URL(string: connection.host + "/api/2.0/unity-catalog/connections/\(connectionName)/proxy/")!
    }

    package static func signInPageURL(for connection: DatabricksConnection) -> URL {
        URL(string: connection.host + "/explore/connections/\(connectionName)")!
    }

    private var connection: DatabricksConnection? {
        guard let connectionID = selectedProvider.databricksConnectionID
        else { return nil }
        return connectionLookup(connectionID)
    }

    package var isProxyActive: Bool { connection != nil }

    /// Where the user grants or fixes Google access for the active Databricks connection.
    package var connectionPageURL: URL? { connection.map { Self.signInPageURL(for: $0) } }

    package var isConfigured: Bool { isProxyActive || direct?.isConfigured == true }

    private func isDisconnected(_ connection: DatabricksConnection) -> Bool {
        userDefaults.bool(for: PreferenceKey(Self.disconnectedKey(for: connection)))
    }

    /// True while Dahlia restores through the proxy on every launch, whether or not that currently succeeds.
    package var restoresThroughProxy: Bool {
        connection.map { !isDisconnected($0) } ?? false
    }

    private func directDisconnectedKey(for provider: GoogleCalendarProvider) -> String {
        "googleCapabilityDisconnected.\(provider.storageKey).calendar"
    }

    private var isDirectDisconnected: Bool {
        userDefaults.bool(for: PreferenceKey(directDisconnectedKey(for: selectedProvider)))
    }

    package var hasPreviousSignIn: Bool {
        get async {
            guard let connection else {
                guard !isDirectDisconnected, let direct else { return false }
                return await direct.hasPreviousSignIn
            }
            return !isDisconnected(connection)
        }
    }

    package func restorePreviousSignIn() async throws -> GoogleSession {
        guard let connection else {
            guard !isDirectDisconnected, let direct else { throw GoogleSignInError.noPreviousSignIn }
            return try await direct.restorePreviousSignIn()
        }
        guard !isDisconnected(connection) else { throw GoogleSignInError.noPreviousSignIn }
        do {
            return try await proxySession(for: connection, interactive: false)
        } catch let error where Self.isUnusableRoute(error) {
            // An unavailable explicitly selected route stays signed out; Connect reports the authorization error.
            throw GoogleSignInError.noPreviousSignIn
        }
    }

    package func signIn(presentation: any AuthenticationWindowPresenting, requestedScopes: Set<String>) async throws -> GoogleSession {
        try Task.checkCancellation()
        let id = UUID()
        let task = Task { try await connect(presentation: presentation, requestedScopes: requestedScopes) }
        connectTasks[id] = task
        defer { connectTasks[id] = nil }
        return try await withTaskCancellationHandler {
            let result = await task.result
            guard !task.isCancelled else { throw CancellationError() }
            return try result.get()
        } onCancel: {
            task.cancel()
        }
    }

    private func connect(presentation: any AuthenticationWindowPresenting, requestedScopes: Set<String>) async throws -> GoogleSession {
        try Task.checkCancellation()
        let selected = selectedProvider
        let revision = routeRevision
        guard let connection else {
            guard let direct else { throw GoogleSignInError.noPreviousSignIn }
            var restored: GoogleSession?
            do {
                restored = await direct.hasPreviousSignIn ? try await direct.restorePreviousSignIn() : nil
            } catch GoogleSignInError.reauthenticationRequired {
                restored = nil
            }
            if let session = restored, session.hasScopes(requestedScopes) {
                do {
                    _ = try await apiClient.fetchCalendarList(session: session)
                } catch GoogleCalendarAPIError.httpError(statusCode: 401, detail: _) {
                    restored = nil
                }
            }
            try checkCurrentRoute(selected, revision: revision)
            let session = if let restored, restored.hasScopes(requestedScopes) {
                restored
            } else {
                try await direct.signIn(presentation: presentation, requestedScopes: requestedScopes)
            }
            try checkCurrentRoute(selected, revision: revision)
            let key = directDisconnectedKey(for: selected)
            let wasDisconnected = userDefaults.bool(for: PreferenceKey(key))
            userDefaults.remove(for: PreferenceKey<Any>(key))
            if wasDisconnected {
                NotificationCenter.default.post(name: sessionDidChangeNotification, object: nil)
            }
            return session
        }
        // Only this pre-check may open the Databricks login; every later token use is unattended.
        // Only a missing Google credential opens the page; any other error surfaces, and Settings then offers the page.
        if let session = try await proxySessionIfAuthorized(for: connection, interactive: true) {
            try checkCurrentRoute(selected, revision: revision)
            return markConnected(session, for: connection)
        }

        try checkCurrentRoute(selected, revision: revision)
        guard presentation.open(Self.signInPageURL(for: connection), activatesApp: false) else {
            throw OAuthError.browserCouldNotOpen
        }
        // The proxy has no callback, so poll for up to 3 minutes while Databricks reports no Google credential.
        // Any other failure (e.g. 400 "Unable to load OAuth Config" on a vanity host) ends the wait and is shown.
        for _ in 0 ..< 60 {
            try await Task.sleep(for: .seconds(3))
            if let session = try await proxySessionIfAuthorized(for: connection) {
                try checkCurrentRoute(selected, revision: revision)
                presentation.activate()
                return markConnected(session, for: connection)
            }
        }
        throw GoogleSignInError.authorizationTimedOut
    }

    private func checkCurrentRoute(_ selected: GoogleCalendarProvider, revision: UInt64) throws {
        try Task.checkCancellation()
        guard selectedProvider == selected, routeRevision == revision else { throw CancellationError() }
    }

    package func refreshCurrentSession() async throws -> GoogleSession? {
        guard let connection else {
            guard !isDirectDisconnected, let direct else { return nil }
            return try await direct.refreshCurrentSession()
        }
        guard !isDisconnected(connection) else { return nil }
        return try await proxySession(for: connection, interactive: false)
    }

    package func disconnect() async throws {
        guard let connection else {
            let selected = selectedProvider
            if selected.googleAccountID != nil {
                userDefaults.set(true, for: PreferenceKey(directDisconnectedKey(for: selected)))
                NotificationCenter.default.post(name: sessionDidChangeNotification, object: nil)
            } else { try await direct?.disconnect() }
            return
        }
        // The Google grant stays in Databricks; revoke it on the connection page.
        userDefaults.set(true, for: PreferenceKey(Self.disconnectedKey(for: connection)))
        NotificationCenter.default.post(name: sessionDidChangeNotification, object: nil)
    }

    private func markConnected(_ session: GoogleSession, for connection: DatabricksConnection) -> GoogleSession {
        userDefaults.remove(for: PreferenceKey<Any>(Self.disconnectedKey(for: connection)))
        NotificationCenter.default.post(name: sessionDidChangeNotification, object: nil)
        return session
    }

    private func proxySessionIfAuthorized(
        for connection: DatabricksConnection,
        interactive: Bool = false
    ) async throws -> GoogleSession? {
        do {
            return try await proxySession(for: connection, interactive: interactive)
        } catch let error as GoogleCalendarAPIError where Self.isNotAuthorized(error) {
            return nil
        }
    }

    /// Resolves the account from the primary calendar; the connection grants
    /// calendar.readonly only, so userinfo is unavailable.
    private func proxySession(
        for connection: DatabricksConnection,
        interactive: Bool
    ) async throws -> GoogleSession {
        let token = try await oauth.accessToken(connectionID: connection.id, interactive: interactive)
        func session(_ account: GoogleCalendarAccount) -> GoogleSession {
            GoogleSession(
                account: account,
                accessToken: token,
                grantedScopes: GoogleOAuthScope.calendar,
                apiBaseURL: Self.proxyBaseURL(for: connection)
            )
        }
        let placeholder = GoogleCalendarAccount(id: connection.host, displayName: L10n.googleCalendarUnknownAccount, email: "")
        let calendars = try await apiClient.fetchCalendarList(session: session(placeholder))
        let primary = calendars.first(where: \.isPrimary)
        let displayed = primary ?? calendars.first
        let resolved = displayed.map { GoogleCalendarAccount(id: $0.id, displayName: $0.title, email: "") } ?? placeholder
        var result = session(resolved)
        result.isAccountIdentityVerified = primary != nil
        return result
    }

    /// A route Databricks rejected for this user: no Databricks credential, a Databricks token request rejected with a
    /// 4xx, a proxy JSON-RPC error, or a non-transient 4xx whose body is not Google's (404 RESOURCE_DOES_NOT_EXIST for a missing connection,
    /// 401/403 for a bad token, 400 on a vanity host). Google's forwarded errors, rate limits, 5xx, and network
    /// failures surface.
    package static func isUnusableRoute(_ error: Error) -> Bool {
        switch error {
        case OAuthError.noCredential:
            true
        case let OAuthError.tokenRequestFailed(statusCode):
            isClientError(statusCode)
        case GoogleCalendarAPIError.proxyError:
            true
        case let error as GoogleCalendarAPIError:
            if case let .httpError(statusCode, _) = error { isClientError(statusCode) && !error.isGoogleError } else { false }
        default:
            false
        }
    }

    private static func isClientError(_ statusCode: Int) -> Bool {
        (400 ..< 500).contains(statusCode) && ![408, 429].contains(statusCode)
    }

    /// Unity Catalog has no Google credential for this user on the connection. Observed 2026-11-06: HTTP 200 with a
    /// JSON-RPC error whose error_code is UNAUTHENTICATED ("Credential for user identity('…') is not found for the
    /// connection '…'. Please login first …"). Bad Databricks tokens are real HTTP 401/403 and never match.
    package static func isNotAuthorized(_ error: GoogleCalendarAPIError) -> Bool {
        if case .proxyError(errorCode: "UNAUTHENTICATED", _) = error { return true }
        return false
    }
}
