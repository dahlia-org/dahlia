import DahliaProviderAccounts
@testable import DahliaAI
@testable import DahliaDomain
#if canImport(Testing)
    import Foundation
    import Testing
    @testable import Dahlia
    @testable import DahliaUI

    @MainActor
    final class SettingsCatalogFixture {
        let suite = "SettingsCatalog.\(UUID())"
        let defaults: UserDefaults
        let settings: AppSettings
        let workspaceSettings: WorkspaceAISettingsModel
        let catalog: SettingsCatalog

        init() throws {
            defaults = try #require(UserDefaults(suiteName: suite))
            workspaceSettings = WorkspaceAISettingsModel(
                setupDefaults: defaults, activateRuntime: { _ in },
                databricksService: DatabricksOAuthService(
                    directory: TestProviderAccounts.directory,
                    storage: DatabricksTestStorage().storage,
                    authorize: { _ in throw OAuthError.browserCouldNotOpen }
                )
            )
            settings = AppSettings(
                workspaceAISettings: workspaceSettings, workspaceSelection: workspaceSettings.workspaceSelection,
                appearanceDefaults: defaults, generalDefaults: defaults
            )
            catalog = SettingsCatalog(
                settings: settings, workspaceSettings: workspaceSettings,
                packages: PiPackageService(locator: .init(applicationSupportURL: FileManager.default.temporaryDirectory.appending(path: suite)))
            )
        }

        isolated deinit { defaults.removePersistentDomain(forName: suite) }
    }
#endif
