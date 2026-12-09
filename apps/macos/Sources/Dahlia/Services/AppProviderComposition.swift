import DahliaAI
import DahliaDomain
import DahliaFoundation
import DahliaProviderAccounts
import DahliaUI

/// Provider persistence and content services are prepared before Pi or feature construction.
@MainActor
struct AppProviderComposition {
    let accounts: ProviderAccountDatabase
    let oauth: DatabricksOAuthService
    let images: ScreenshotContentProvider
    let imageLoader: ScreenshotImageLoader
    let packages: PiPackageService
    let packageSettings: PiPackageSettingsModel

    init(prepared: PreparedAppDatabase, preferences: PreferencesStore) {
        let accounts = ProviderAccountDatabase()
        accounts.configure(prepared.database.dataStore)
        accounts.directory.setDatabricksConnections(prepared.providerConnections)
        self.accounts = accounts
        oauth = DatabricksOAuthService.browser(resources: .application, accounts: accounts, preferences: preferences.access)
        let images = ScreenshotContentProvider(errorReporter: ErrorReportingService())
        self.images = images
        imageLoader = ScreenshotImageLoader(contentProvider: images)
        let packages = PiPackageService(preferences: preferences.access)
        self.packages = packages
        packageSettings = PiPackageSettingsModel(service: packages)
    }
}
