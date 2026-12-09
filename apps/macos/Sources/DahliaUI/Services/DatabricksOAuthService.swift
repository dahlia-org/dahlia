import AppKit
import DahliaDomain
import DahliaFoundation
import DahliaProviderAccounts
import Foundation

package extension DatabricksOAuthService {
    static func browser(
        resources: ResourceLocator = .unavailable,
        accounts: ProviderAccountDatabase = ProviderAccountDatabase(),
        preferences: PreferencesAccess = PreferencesAccess()
    ) -> DatabricksOAuthService {
        DatabricksOAuthService(directory: accounts.directory, storage: .local(preferences: preferences, didSaveConnections: { connections in
            accounts.didSaveConnections(connections)
        }, database: accounts.current), authorize: {
            try await Self.authorizeInBrowser($0, callbackPage: { OAuthCallbackPage.html(succeeded: $0, resources: resources) })
        })
    }
}

package extension DatabricksOAuthService {
    static func authorizeInBrowser(
        _ authorizationURL: @Sendable (_ redirectURI: String) throws -> URL,
        callbackPage: @escaping @Sendable (Bool) -> String
    ) async throws -> (callback: URL, redirectURI: String) {
        let (server, redirectURI) = try await makeCallbackServer(callbackPage: callbackPage)
        try Task.checkCancellation()
        let url = try authorizationURL(redirectURI)
        let opened = try await MainActor.run {
            try Task.checkCancellation()
            return NSWorkspace.shared.open(url)
        }
        guard opened else { throw OAuthError.browserCouldNotOpen }
        return try await (callbackURL(from: server), redirectURI)
    }

}
