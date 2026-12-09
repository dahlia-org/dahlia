import DahliaDomain
import DahliaFoundation
import DahliaProviderAccounts
import DahliaUI
import Foundation

extension OTelSettingsModel {
    convenience init(
        defaults: UserDefaults? = nil,
        collector: OTelCollector = .shared,
        oauth: DatabricksOAuthService? = nil,
        providerAccounts: ProviderAccountDatabase = ProviderAccountDatabase(),
        loadOptions: (@MainActor () async -> [Option])? = nil,
        loadLocation: (@MainActor (UUID) async -> DatabricksCatalogSchema?)? = nil
    ) {
        self.init(
            defaults: defaults,
            collector: collector as any OTelCollecting,
            oauth: oauth,
            providerAccounts: providerAccounts,
            loadOptions: loadOptions,
            loadLocation: loadLocation
        )
    }
}
