import DahliaFoundation

package struct AIAccountConfigurationSnapshot: Equatable {
    package let provider: AIAccountProvider?
    package let databricksProfile: String

    package init(provider: AIAccountProvider? = nil, databricksProfile: String) {
        self.provider = provider
        self.databricksProfile = databricksProfile
    }
}

@MainActor
package protocol AIAccountConfigurationStoring: AnyObject {
    var aiAccountConfigurationSnapshot: AIAccountConfigurationSnapshot { get }

    func invalidateAIAccountConfiguration()
    func markAIAccountConfigurationCurrent(
        provider: AIAccountProvider,
        databricksProfile: String
    )
    func selectAIAccountProvider(_ provider: AIAccountProvider)
}

package extension AIAccountConfigurationStoring {
    func restoreAIAccountConfiguration(_ snapshot: AIAccountConfigurationSnapshot) {
        if let provider = snapshot.provider {
            markAIAccountConfigurationCurrent(
                provider: provider,
                databricksProfile: snapshot.databricksProfile
            )
        } else {
            invalidateAIAccountConfiguration()
        }
    }
}

extension AppSettings: AIAccountConfigurationStoring {
    package var aiAccountConfigurationSnapshot: AIAccountConfigurationSnapshot {
        AIAccountConfigurationSnapshot(
            provider: AIAccountProvider(rawValue: values.configuredAIAccountProviderRawValue),
            databricksProfile: values.configuredAIDatabricksProfile
        )
    }
}

package extension AppSettings {
    func invalidateAIAccountConfiguration() { values.invalidateAIAccountConfiguration() }
    func markAIAccountConfigurationCurrent(provider: AIAccountProvider, databricksProfile: String) {
        values.markAIAccountConfigurationCurrent(provider: provider, databricksProfile: databricksProfile)
    }

    func selectAIAccountProvider(_ provider: AIAccountProvider) { values.selectAIAccountProvider(provider) }
}
