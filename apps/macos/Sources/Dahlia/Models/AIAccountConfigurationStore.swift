struct AIAccountConfigurationSnapshot: Equatable {
    let provider: AIAccountProvider?
    let databricksProfile: String
}

@MainActor
protocol AIAccountConfigurationStoring: AnyObject {
    var aiAccountConfigurationSnapshot: AIAccountConfigurationSnapshot { get }

    func invalidateAIAccountConfiguration()
    func markAIAccountConfigurationCurrent(
        provider: AIAccountProvider,
        databricksProfile: String
    )
    func selectAIAccountProvider(_ provider: AIAccountProvider)
}

extension AIAccountConfigurationStoring {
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
    var aiAccountConfigurationSnapshot: AIAccountConfigurationSnapshot {
        AIAccountConfigurationSnapshot(
            provider: AIAccountProvider(rawValue: configuredAIAccountProviderRawValue),
            databricksProfile: configuredAIDatabricksProfile
        )
    }
}
