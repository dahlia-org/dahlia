import AppKit
import CryptoKit
import DahliaDomain
import DahliaFoundation
import Foundation
import Network

package struct GoogleSession: Equatable, Sendable {
    package init(
        account: GoogleCalendarAccount,
        accessToken: String,
        grantedScopes: Set<String>,
        isAccountIdentityVerified: Bool = true,
        apiBaseURL: URL = URL(string: "https://www.googleapis.com/")!
    ) {
        self.account = account
        self.accessToken = accessToken
        self.grantedScopes = grantedScopes
        self.isAccountIdentityVerified = isAccountIdentityVerified
        self.apiBaseURL = apiBaseURL
    }

    package let account: GoogleCalendarAccount
    package let accessToken: String
    package let grantedScopes: Set<String>
    /// A proxy without a primary calendar can read calendars, but cannot identify the Google user.
    package var isAccountIdentityVerified = true
    /// Google API origin, or a Databricks Unity Catalog connection proxy that forwards to it.
    package var apiBaseURL = URL(string: "https://www.googleapis.com/")!

    package func hasScopes(_ scopes: Set<String>) -> Bool {
        scopes.isSubset(of: grantedScopes)
    }
}

package enum GoogleOAuthScope {
    package static let base: Set = [
        "openid",
        "email",
        "profile",
    ]
    package static let calendar: Set = [
        "https://www.googleapis.com/auth/calendar.calendarlist.readonly",
        "https://www.googleapis.com/auth/calendar.events.readonly",
    ]

    /// Only the files Dahlia creates, which is all backups need.
    package static let drive: Set = ["https://www.googleapis.com/auth/drive.file"]
    /// Read access to every Drive file, granted before backups moved to `drive.file`. A new sign-in drops it.
    package static let retiredDrive: Set = ["https://www.googleapis.com/auth/drive.readonly"]

    package static func authorizationScopes(for requestedScopes: Set<String>) -> Set<String> {
        base.union(requestedScopes)
    }
}

/// One provider account's Google credential, which Calendar and Drive share with its generation.
package struct GoogleAuthSessionKind: Hashable, Sendable {
    package init(accountID: UUID?) { self.accountID = accountID }
    package let accountID: UUID?
    package static let calendar = Self(accountID: nil)
    package static let keychainKey = "googleProviderAccountSession"
    package static let retiredKeychainKeys = ["googleCalendarOAuthSession", "googleDriveBackupReadSession", "googleOAuthSession"]

    package func forAccount(_ id: UUID) -> Self { Self(accountID: id) }
    package var keychainKey: String { accountID.map { "\(Self.keychainKey).\($0.uuidString)" } ?? Self.keychainKey }
    package var sessionDidChangeNotification: Notification.Name {
        accountID.map { Notification.Name("GoogleProviderAccountSession.\($0.uuidString)") } ?? .googleSessionDidChange
    }
}

package enum GoogleAuthSessionChangeReason: Equatable, Sendable {
    case disconnected
}

/// NotificationCenter owns and may release its opaque token off the main actor.
/// The buffered stream preserves notification order and returns to MainActor before touching Google account state.
package final class GoogleAuthSessionObserver: @unchecked Sendable {
    let token: NSObjectProtocol
    private let continuation: AsyncStream<Bool>.Continuation
    private let observationTask: Task<Void, Never>

    package init(
        notificationName: Notification.Name,
        handler: @escaping @MainActor @Sendable (Bool) async -> Void
    ) {
        let (stream, continuation) = AsyncStream.makeStream(of: Bool.self)
        self.continuation = continuation
        token = NotificationCenter.default.addObserver(
            forName: notificationName,
            object: nil,
            queue: .main
        ) { notification in
            let forceSignOut = notification.object as? GoogleAuthSessionChangeReason == .disconnected
            continuation.yield(forceSignOut)
        }
        observationTask = Task { @MainActor in
            for await forceSignOut in stream {
                await handler(forceSignOut)
            }
        }
    }

    deinit {
        NotificationCenter.default.removeObserver(token)
        continuation.finish()
        observationTask.cancel()
    }
}

package enum GoogleSignInError: LocalizedError {
    case notConfigured
    case missingPresentingWindow
    case noPreviousSignIn
    case reauthenticationRequired
    case invalidAuthorizationResponse
    case authorizationTimedOut
    case invalidTokenResponse
    case stateMismatch
    case authorizationFailed(String)
    case accountMismatch

    package var errorDescription: String? {
        switch self {
        case .accountMismatch:
            L10n.googleProviderAccountMismatch
        case .notConfigured:
            L10n.googleAccountClientIDMissingMessage
        case .missingPresentingWindow:
            L10n.googleAccountMissingPresentingWindow
        case .noPreviousSignIn, .reauthenticationRequired:
            L10n.googleAccountNoPreviousSession
        case .authorizationTimedOut:
            L10n.googleAccountAuthorizationTimedOut
        case .invalidAuthorizationResponse, .invalidTokenResponse, .stateMismatch:
            L10n.googleAccountUnexpectedResponse
        case let .authorizationFailed(message):
            message
        }
    }
}

package actor GoogleKeychainWorker {
    package init() {}
    private var generations: [String: UInt64] = [:]
    private var activeDisconnectCounts: [String: Int] = [:]

    package func perform<Value: Sendable>(_ operation: @Sendable () throws -> Value) rethrows -> Value {
        try operation()
    }

    package func snapshot<Value: Sendable>(
        for sessionKind: GoogleAuthSessionKind,
        _ operation: @Sendable () throws -> Value
    ) rethrows -> (Value, UInt64) {
        try (operation(), generations[sessionKind.keychainKey, default: 0])
    }

    package func performIfCurrent(
        for sessionKind: GoogleAuthSessionKind,
        generation expectedGeneration: UInt64,
        replacingSession: Bool = false,
        _ operation: @Sendable () throws -> Void
    ) rethrows -> Bool {
        guard activeDisconnectCounts[sessionKind.keychainKey, default: 0] == 0,
              generations[sessionKind.keychainKey, default: 0] == expectedGeneration else { return false }
        try operation()
        if replacingSession { generations[sessionKind.keychainKey, default: 0] &+= 1 }
        return true
    }

    package func beginDisconnect(for sessionKind: GoogleAuthSessionKind) {
        generations[sessionKind.keychainKey, default: 0] &+= 1
        activeDisconnectCounts[sessionKind.keychainKey, default: 0] += 1
    }

    package func finishDisconnect(for sessionKind: GoogleAuthSessionKind) {
        activeDisconnectCounts[sessionKind.keychainKey, default: 0] -= 1
        generations[sessionKind.keychainKey, default: 0] &+= 1
    }

    package func isCurrent(for sessionKind: GoogleAuthSessionKind, generation expectedGeneration: UInt64) -> Bool {
        generations[sessionKind.keychainKey, default: 0] == expectedGeneration
    }
}

@MainActor
package protocol GoogleSignInProviding: AnyObject {
    var isConfigured: Bool { get }
    var hasPreviousSignIn: Bool { get async }
    /// The credential is disabled but its deletion still needs to complete.
    var isDisconnectPending: Bool { get }
    var sessionDidChangeNotification: Notification.Name { get }

    func restorePreviousSignIn() async throws -> GoogleSession
    func signIn(withPresentingWindow window: NSWindow, requestedScopes: Set<String>) async throws -> GoogleSession
    func refreshCurrentSession() async throws -> GoogleSession?
    func disconnect() async throws
}

package extension GoogleSignInProviding {
    var isDisconnectPending: Bool { false }
}

@MainActor
package final class GoogleSignInAdapter: NSObject, GoogleSignInProviding {
    let preferences: PreferencesStore
    /// Keychain keys of the retired Google Drive export: the per-account key is `<prefix>.<scope>`.
    nonisolated static let retiredDriveKeychainKey = "googleDriveOAuthSession"
    nonisolated static let keychainWorker = GoogleKeychainWorker()
    private static var storageGenerations: [UUID: UUID] = [:]

    package static func storageGeneration(accountID: UUID) -> UUID {
        if let generation = storageGenerations[accountID] { return generation }
        let generation = UUID()
        storageGenerations[accountID] = generation
        return generation
    }

    package static func invalidateStorageAuthorization(accountID: UUID) {
        storageGenerations[accountID] = UUID()
    }

    package static func validateStorageGeneration(_ generation: UUID?, accountID: UUID) throws {
        guard generation == storageGeneration(accountID: accountID) else { throw CancellationError() }
    }

    nonisolated static let disconnectPendingUserDefaultsKeyPrefix = "googleOAuthDisconnectPending"
    private static let authorizationEndpoint = URL(string: "https://accounts.google.com/o/oauth2/v2/auth")!
    static let tokenEndpoint = URL(string: "https://oauth2.googleapis.com/token")!
    static let userInfoEndpoint = URL(string: "https://openidconnect.googleapis.com/v1/userinfo")!
    static let tokenRefreshLeeway: TimeInterval = 60

    private let callbackPage: @Sendable (Bool) -> String
    let sessionKind: GoogleAuthSessionKind
    let urlSession: URLSession
    package var expectedAccountID: String?

    package var isConfigured: Bool {
        GoogleCalendarConfiguration.isConfigured
    }

    package var hasPreviousSignIn: Bool {
        get async {
            let disconnectPending = isDisconnectPending
            guard !disconnectPending else { return false }
            let sessionKind = sessionKind
            let hasStoredSession = await Self.loadStoredSessionSnapshot(sessionKind: sessionKind).lookup != nil
            return Self.shouldRestoreStoredSession(
                disconnectPending: isDisconnectPending,
                hasStoredSession: hasStoredSession
            )
        }
    }

    package var sessionDidChangeNotification: Notification.Name {
        sessionKind.sessionDidChangeNotification
    }

    package init(
        callbackPage: @escaping @Sendable (Bool) -> String = { OAuthCallbackHTML.html(succeeded: $0) },
        preferences: PreferencesStore? = nil,
        accountID: UUID? = nil,
        expectedAccountID: String? = nil,
        sessionKind: GoogleAuthSessionKind = .calendar,
        urlSession: URLSession = .shared
    ) {
        self.preferences = preferences ?? PreferencesStore()
        self.callbackPage = callbackPage
        self.sessionKind = accountID.map { sessionKind.forAccount($0) } ?? sessionKind
        self.urlSession = urlSession
        self.expectedAccountID = expectedAccountID
        super.init()
    }

    package func restorePreviousSignIn() async throws -> GoogleSession {
        guard let storedSessionLookup = await storedSessionLookup() else {
            throw GoogleSignInError.noPreviousSignIn
        }

        let refreshed = try await refreshedSession(from: storedSessionLookup.session)
        guard !isDisconnectPending else {
            throw GoogleSignInError.noPreviousSignIn
        }
        guard await save(refreshed, migrating: storedSessionLookup, generation: storedSessionLookup.generation) else {
            throw GoogleSignInError.noPreviousSignIn
        }
        guard !isDisconnectPending else {
            throw GoogleSignInError.noPreviousSignIn
        }
        if refreshed.grantedScopes != storedSessionLookup.session.grantedScopes {
            postSessionChange(disconnected: false)
        }
        return refreshed.session
    }

    package func signIn(withPresentingWindow window: NSWindow, requestedScopes: Set<String>) async throws -> GoogleSession {
        if let id = sessionKind.accountID { Self.invalidateStorageAuthorization(accountID: id) }
        guard let clientID = GoogleCalendarConfiguration.clientID else {
            throw GoogleSignInError.notConfigured
        }

        let sessionKind = sessionKind
        let previousSessionSnapshot = await Self.loadStoredSessionSnapshot(sessionKind: sessionKind)
        let previousSessionLookup = isDisconnectPending ? nil : previousSessionSnapshot.lookup
        let authorizationScopes = Self.authorizationScopesForSignIn(
            requestedScopes: requestedScopes, held: previousSessionLookup?.session.grantedScopes ?? []
        )
        let clientSecret = await Self.loadClientSecret()
        let pkce = PKCE.generate()
        let state = PKCE.randomURLSafeString(length: 32)
        let redirectServer = try await OAuthLoopbackRedirectServer(callbackPage: callbackPage)
        let redirect = redirectServer.redirectURL
        let authorizationURL = Self.makeAuthorizationURL(
            clientID: clientID,
            redirectURL: redirect,
            codeChallenge: pkce.codeChallenge,
            state: state,
            scopes: authorizationScopes,
            loginHint: previousSessionLookup?.session.account.email
        )

        try Task.checkCancellation()
        window.orderFrontRegardless()
        NSApp.activate(ignoringOtherApps: true)
        guard NSWorkspace.shared.open(authorizationURL) else {
            throw GoogleSignInError.invalidAuthorizationResponse
        }

        let callbackURL = try await redirectServer.waitForCallback()
        NSApp.activate(ignoringOtherApps: true)

        let code = try Self.extractAuthorizationCode(from: callbackURL, expectedState: state)
        let tokenResponse = try await exchangeAuthorizationCode(
            clientID: clientID,
            clientSecret: clientSecret,
            redirectURL: redirect,
            code: code,
            codeVerifier: pkce.codeVerifier
        )
        let account = try await fetchAccount(accessToken: tokenResponse.accessToken)
        if let expected = expectedAccountID ?? previousSessionSnapshot.lookup?.session.account.id, expected != account.id {
            throw GoogleSignInError.accountMismatch
        }
        let session = StoredGoogleSession(
            account: account,
            accessToken: tokenResponse.accessToken,
            refreshToken: tokenResponse
                .refreshToken ?? (previousSessionLookup?.session.account.id == account.id ? previousSessionLookup?.session.refreshToken : nil),
            expirationDate: tokenResponse.expirationDate,
            grantedScopes: tokenResponse.grantedScopes ?? authorizationScopes
        )
        guard await save(session, migrating: previousSessionLookup, generation: previousSessionSnapshot.generation, replacingSession: true) else {
            throw CancellationError()
        }
        // Also invalidate transfers started while the browser sign-in was pending.
        if let id = sessionKind.accountID { Self.invalidateStorageAuthorization(accountID: id) }
        clearDisconnectPending()
        guard await Self.keychainWorker.isCurrent(
            for: sessionKind,
            generation: previousSessionSnapshot.generation &+ 1
        ) else {
            throw CancellationError()
        }
        guard !isDisconnectPending else {
            throw CancellationError()
        }
        postSessionChange(disconnected: false)
        return session.session
    }

    package func refreshCurrentSession() async throws -> GoogleSession? {
        guard let storedSessionLookup = await storedSessionLookup() else {
            return nil
        }

        let refreshed = try await refreshedSession(from: storedSessionLookup.session)
        guard !isDisconnectPending else { return nil }
        guard await save(refreshed, migrating: storedSessionLookup, generation: storedSessionLookup.generation) else { return nil }
        guard !isDisconnectPending else { return nil }
        if refreshed.grantedScopes != storedSessionLookup.session.grantedScopes {
            postSessionChange(disconnected: false)
        }
        return refreshed.session
    }

    package func disconnect() async throws {
        if let id = sessionKind.accountID { Self.invalidateStorageAuthorization(accountID: id) }
        markDisconnectPending(for: sessionKind)
        await Self.keychainWorker.beginDisconnect(for: sessionKind)
        let deletionError: Error?
        do {
            try await clearStoredSession()
            clearDisconnectPending()
            deletionError = nil
        } catch {
            deletionError = error
        }
        await Self.keychainWorker.finishDisconnect(for: sessionKind)
        postSessionChange(disconnected: true)
        if let deletionError {
            throw deletionError
        }
    }

    package nonisolated static func authorizationScopesForSignIn(requestedScopes: Set<String>, held: Set<String>) -> Set<String> {
        GoogleOAuthScope.authorizationScopes(for: requestedScopes.union(held.subtracting(GoogleOAuthScope.retiredDrive)))
    }

    package static func makeAuthorizationURL(
        clientID: String,
        redirectURL: URL,
        codeChallenge: String,
        state: String,
        scopes: Set<String>,
        loginHint: String? = nil
    ) -> URL {
        var components = URLComponents(url: authorizationEndpoint, resolvingAgainstBaseURL: false)!
        components.queryItems = [
            .init(name: "client_id", value: clientID),
            .init(name: "redirect_uri", value: redirectURL.absoluteString),
            .init(name: "response_type", value: "code"),
            .init(name: "scope", value: scopes.sorted().joined(separator: " ")),
            .init(name: "access_type", value: "offline"),
            // No `include_granted_scopes`: a Drive grant from the retired export must not ride along on Calendar tokens.
            .init(name: "prompt", value: loginHint == nil ? "select_account consent" : "consent"),
            .init(name: "code_challenge", value: codeChallenge),
            .init(name: "code_challenge_method", value: "S256"),
            .init(name: "state", value: state),
        ]
        if let loginHint { components.queryItems?.append(.init(name: "login_hint", value: loginHint)) }
        return components.url!
    }

    package static func extractAuthorizationCode(from callbackURL: URL, expectedState: String) throws -> String {
        guard callbackURL.host == "127.0.0.1",
              callbackURL.path == "/oauth2redirect",
              let components = URLComponents(url: callbackURL, resolvingAgainstBaseURL: false) else {
            throw GoogleSignInError.invalidAuthorizationResponse
        }

        var queryItems: [String: String] = [:]
        for item in components.queryItems ?? [] {
            guard let value = item.value, queryItems[item.name] == nil else {
                throw GoogleSignInError.invalidAuthorizationResponse
            }
            queryItems[item.name] = value
        }
        if let error = queryItems["error"] {
            let description = queryItems["error_description"] ?? error
            throw GoogleSignInError.authorizationFailed(description)
        }

        guard queryItems["state"] == expectedState else {
            throw GoogleSignInError.stateMismatch
        }

        guard let code = queryItems["code"], !code.isEmpty else {
            throw GoogleSignInError.invalidAuthorizationResponse
        }

        return code
    }

    static func formEncoded(_ parameters: [String: String]) -> String {
        parameters
            .sorted { $0.key < $1.key }
            .map { key, value in
                "\(urlEncode(key))=\(urlEncode(value))"
            }
            .joined(separator: "&")
    }

    private static func urlEncode(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: .urlQueryValueAllowed) ?? value
    }

    static func responseDetail(from data: Data) -> String? {
        guard let payload = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return String(data: data, encoding: .utf8)
        }

        if let errorDescription = payload["error_description"] as? String {
            return errorDescription
        }
        if let error = payload["error"] as? String {
            return error
        }
        return String(data: data, encoding: .utf8)
    }
}

struct StoredGoogleSession: Codable, Sendable {
    let account: GoogleCalendarAccount
    let accessToken: String
    let refreshToken: String?
    let expirationDate: Date
    let grantedScopes: Set<String>

    var session: GoogleSession {
        GoogleSession(account: account, accessToken: accessToken, grantedScopes: grantedScopes)
    }
}

struct StoredGoogleSessionLookup: Sendable {
    let session: StoredGoogleSession
    let keychainKey: String
    let generation: UInt64

    init(session: StoredGoogleSession, keychainKey: String, generation: UInt64 = 0) {
        self.session = session
        self.keychainKey = keychainKey
        self.generation = generation
    }
}

struct StoredGoogleSessionSnapshot: Sendable {
    let lookup: StoredGoogleSessionLookup?
    let generation: UInt64
}

package struct GoogleTokenPayload: Decodable {
    package let scope: String?
    package let accessToken: String
    package let refreshToken: String?
    package let expiresIn: Int

    /// OAuth omits scope only when it equals the originally authorized scopes; an explicit empty value grants nothing.
    package var grantedScopes: Set<String>? { scope.map { Set($0.split(whereSeparator: \.isWhitespace).map(String.init)) } }

    enum CodingKeys: String, CodingKey {
        case scope
        case accessToken = "access_token"
        case refreshToken = "refresh_token"
        case expiresIn = "expires_in"
    }
}

struct TokenResponse {
    let accessToken: String
    let refreshToken: String?
    let expirationDate: Date
    let grantedScopes: Set<String>?
}

struct UserInfoPayload: Decodable {
    let subject: String
    let name: String?
    let email: String?

    enum CodingKeys: String, CodingKey {
        case subject = "sub"
        case name
        case email
    }
}

private struct PKCE {
    let codeVerifier: String
    let codeChallenge: String

    static func generate() -> Self {
        let verifier = randomURLSafeString(length: 64)
        let challenge = Data(CryptoKit.SHA256.hash(data: Data(verifier.utf8))).base64URLEncoded
        return Self(codeVerifier: verifier, codeChallenge: challenge)
    }

    fileprivate static func randomURLSafeString(length: Int) -> String {
        let bytes = (0 ..< length).map { _ in UInt8.random(in: 0 ... 255) }
        return Data(bytes).base64URLEncoded
    }
}

private extension Data {
    var base64URLEncoded: String {
        base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

private extension CharacterSet {
    static let urlQueryValueAllowed: CharacterSet = {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: ":#[]@!$&'()*+,;=")
        return allowed
    }()
}
