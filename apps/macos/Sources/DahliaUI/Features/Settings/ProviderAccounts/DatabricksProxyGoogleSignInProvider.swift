import DahliaDomain
import DahliaFoundation
import DahliaProviderAccounts
import Foundation

package extension DatabricksProxyGoogleSignInProvider {
    convenience init(
        resources: ResourceLocator = .unavailable,
        directory: ProviderAccountDirectory? = nil,
        provider: GoogleCalendarProvider? = nil,
        direct: (any GoogleSignInProviding)? = nil,
        directProviderFactory: (@MainActor (GoogleProviderAccount) -> any GoogleSignInProviding)? = nil,
        oauth: DatabricksOAuthService? = nil,
        connectionLookup: (@MainActor (UUID) -> DatabricksConnection?)? = nil,
        apiClient: any GoogleCalendarAPIClientProviding = GoogleCalendarAPIClient(),
        userDefaults: UserDefaults? = nil,
        connectionChangeNotification: Notification.Name = .databricksConnectionDidChange
    ) {
        let oauth = oauth ?? .browser(resources: resources, accounts: ProviderAccountDatabase(directory: directory ?? ProviderAccountDirectory()))
        let preferences = userDefaults.map { PreferencesStore(defaults: $0) } ?? PreferencesStore()
        self.init(
            provider: provider, direct: direct,
            directProviderFactory: directProviderFactory ?? {
                GoogleSignInAdapter(
                    callbackPage: { OAuthCallbackPage.html(succeeded: $0, resources: resources) }, preferences: preferences,
                    accountID: $0.id, expectedAccountID: $0.account.id
                )
            },
            oauth: oauth,
            connectionLookup: connectionLookup ?? { id in
                oauth.directory.databricksConnections().first { $0.id == id }.map {
                    DatabricksConnection(id: $0.id, host: $0.workspaceURL.absoluteString)
                }
            },
            apiClient: apiClient,
            userDefaults: preferences.defaults, connectionChangeNotification: connectionChangeNotification
        )
    }
}
