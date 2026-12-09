import DahliaCalendar
import DahliaDomain
import DahliaFoundation
import DahliaProviderAccounts
import Foundation

package extension CalendarProviderCollection {
    convenience init(
        resources: ResourceLocator = .unavailable,
        directory: ProviderAccountDirectory? = nil,
        defaults: UserDefaults? = nil,
        observesChanges: Bool = true,
        notificationCenter: NotificationCenter = .default,
        loadConnections: (@MainActor () async throws -> [CalendarProviderConnection])? = nil,
        makeStore: (@MainActor (CalendarProviderConnection) -> (any CalendarConnectionStore)?)? = nil,
        oauth: DatabricksOAuthService? = nil
    ) {
        let oauth = oauth ?? .browser(resources: resources, accounts: ProviderAccountDatabase(directory: directory ?? ProviderAccountDirectory()))
        let preferences = defaults.map { PreferencesStore(defaults: $0) } ?? PreferencesStore()
        self.init(
            preferences: preferences, observesChanges: observesChanges, notificationCenter: notificationCenter,
            loadConnections: loadConnections ?? { try await Self.registeredConnections(oauth: oauth) },
            makeStore: makeStore ?? { Self.defaultStore($0, resources: resources, preferences: preferences, oauth: oauth) }
        )
    }

    static func registeredConnections(oauth: DatabricksOAuthService = .browser()) async throws -> [CalendarProviderConnection] {
        let databricks = try await oauth.connections()
        return oauth.directory.googleConnections().map {
            CalendarProviderConnection(provider: .google(connectionID: $0.id), service: .googleCalendar, displayName: $0.displayName)
        } + databricks.map {
            CalendarProviderConnection(provider: .databricks(connectionID: $0.id), service: .googleCalendar, displayName: $0.displayName)
        }
    }

    static func defaultStore(
        _ connection: CalendarProviderConnection,
        resources: ResourceLocator = .unavailable,
        preferences: PreferencesStore,
        oauth: DatabricksOAuthService = .browser()
    ) -> (any CalendarConnectionStore)? {
        switch connection.service {
        case .microsoft365: return nil
        case .googleCalendar: break
        }
        guard let route = connection.googleRoute else { return nil }
        let directory = DahliaApplicationSupport.currentDirectoryURL.appending(path: "Caches/GoogleCalendar", directoryHint: .isDirectory)
        return GoogleCalendarStore(
            directory: oauth.directory,
            signInProvider: DatabricksProxyGoogleSignInProvider(
                resources: resources,
                provider: route,
                oauth: oauth,
                userDefaults: preferences.defaults
            ),
            provider: route,
            initiallyActive: false, preferences: preferences,
            presentationProvider: { NativeAuthenticationWindow.current },
            eventsCacheDirectory: directory,
            reportError: { _ in FeatureErrorReporter.captureSanitized(.googleCalendar) }
        )
    }
}
