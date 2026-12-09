import DahliaAI
import DahliaCalendar
import DahliaCapture
import DahliaDomain
import DahliaFoundation
import DahliaProviderAccounts

@MainActor
package struct RuntimePresentationScope {
    package let pi: PiApplicationServices
    package let settings: AppSettings
    package let workspaceSettings: WorkspaceAISettingsModel
    package let tracingSettings: OTelSettingsModel
    package let googleAccounts: GoogleProviderAccountsModel
    package let packageSettings: PiPackageSettingsModel
    package let imageLoader: ScreenshotImageLoader

    package init(
        pi: PiApplicationServices,
        settings: AppSettings,
        workspaceSettings: WorkspaceAISettingsModel,
        tracingSettings: OTelSettingsModel,
        googleAccounts: GoogleProviderAccountsModel,
        packageSettings: PiPackageSettingsModel,
        imageLoader: ScreenshotImageLoader
    ) {
        self.pi = pi
        self.settings = settings
        self.workspaceSettings = workspaceSettings
        self.tracingSettings = tracingSettings
        self.googleAccounts = googleAccounts
        self.packageSettings = packageSettings
        self.imageLoader = imageLoader
    }
}
