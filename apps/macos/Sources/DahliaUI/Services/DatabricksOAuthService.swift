import DahliaDomain
import DahliaFoundation
import DahliaProviderAccounts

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
