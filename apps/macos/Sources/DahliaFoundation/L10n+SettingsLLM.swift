import Foundation

public extension L10n {

    // MARK: - Settings (LLM)

    static var model: String { String(localized: "Model", bundle: bundle) }
    static func piRequestedModelUnavailable(_ model: String) -> String { String(
        localized: "Requested Pi model is unavailable: \(model)",
        bundle: bundle
    ) }
    static var helperNotBundled: String { String(
        localized: "Dahlia's helper files are unavailable. Run Dahlia with scripts/run-dev.sh or install a signed app build.",
        bundle: bundle
    ) }
    static func piLaunchFailed(_ detail: String) -> String { String(
        localized: "Could not start Pi: \(detail)",
        bundle: bundle
    ) }
    static var piNotLoggedIn: String { String(
        localized: "Pi is not signed in. Sign in under Settings > Providers, then try again.",
        bundle: bundle
    ) }
    static func piLoginFailed(_ detail: String) -> String { String(
        localized: "Pi sign-in failed: \(detail)",
        bundle: bundle
    ) }
    static var piLoginFailedWithoutDetail: String { String(localized: "Pi sign-in failed.", bundle: bundle) }
    static var piLoginPageCouldNotOpen: String { String(
        localized: "Could not open the Pi sign-in page.",
        bundle: bundle
    ) }
    static var piProcessExited: String { String(localized: "Pi exited unexpectedly.", bundle: bundle) }
    static func piProcessExitedWithDetail(_ detail: String) -> String { String(
        localized: "Pi exited unexpectedly: \(detail)",
        bundle: bundle
    ) }
    static func piRequestTimedOut(_ operation: String) -> String { String(
        localized: "Pi did not respond in time (\(operation)). Try again.",
        bundle: bundle
    ) }
    static var piInvalidResponse: String { String(localized: "Pi returned an invalid response.", bundle: bundle) }
    static func piProviderSignInRequired(_ provider: String) -> String { String(
        localized: "The model's provider \(provider) is not signed in. Sign in again under Settings > Providers, or choose another model.",
        bundle: bundle
    ) }
    static func piRequestFailed(_ detail: String) -> String { String(
        localized: "Pi request failed: \(detail)",
        bundle: bundle
    ) }
    static var piTurnFailed: String { String(localized: "Pi could not complete the request.", bundle: bundle) }
    static var piTurnInterrupted: String { String(localized: "Pi generation was interrupted.", bundle: bundle) }
    static var aiBackendResetForSafety: String {
        String(localized: "The AI backend was restarted to stop an unconfirmed operation safely.", bundle: bundle)
    }

    static var approvalNoLongerPending: String {
        String(localized: "This approval request is no longer pending.", bundle: bundle)
    }

    static var account: String { String(localized: "Account", bundle: bundle) }
    static var accountsSettingsGroup: String { String(localized: "settings.group.accounts", bundle: bundle) }
    static var developerSettingsGroup: String { String(localized: "settings.group.developer", bundle: bundle) }
    static var agentPiAndChatTab: String { String(localized: "settings.agents.tab.piAndChat", bundle: bundle) }
    static var dataSettingsGroup: String { String(localized: "settings.group.data", bundle: bundle) }
    static var recordingAndTranscription: String { String(localized: "settings.meetings.title", bundle: bundle) }
    static var agentSettingsGroup: String { String(localized: "settings.group.agent", bundle: bundle) }
    static var settingsConnectorsIntro: String { String(localized: "settings.connectors.intro", bundle: bundle) }

    static var chatGPTSubscription: String { String(localized: "ChatGPT Subscription", bundle: bundle) }
    static var databricks: String { String(localized: "Databricks", bundle: bundle) }
    static var unityGateway: String { String(localized: "Unity Gateway", bundle: bundle) }
    static var dataProtection: String { String(localized: "settings.dataProtection", bundle: bundle) }
    static var settingsBackupsIntro: String { String(localized: "settings.backups.intro", bundle: bundle) }
    static var settingsBadgeBeta: String { String(localized: "settings.badge.beta", bundle: bundle) }
    static var agentAdvancedSettings: String { String(localized: "settings.agents", bundle: bundle) }
    static var settingsModelsIntro: String { String(localized: "settings.models.intro", bundle: bundle) }
    static var settingsAgentsIntro: String { String(localized: "settings.agents.intro", bundle: bundle) }
    static var settingsMeetingsIntro: String { String(localized: "settings.meetings.intro", bundle: bundle) }
    static var settingsDahliaMCPIntro: String { String(localized: "settings.dahliaMCP.intro", bundle: bundle) }
    static var unityGatewayMCPs: String { String(localized: "settings.agents.unityGatewayMCPs", bundle: bundle) }
    static var mcpLoadingServices: String { String(localized: "settings.agents.mcpLoadingServices", bundle: bundle) }
    static var mcpNoServices: String { String(localized: "settings.agents.mcpNoServices", bundle: bundle) }
    static var mcpRemoveWorkspaceDescription: String { String(localized: "settings.agents.mcpRemoveWorkspaceDescription", bundle: bundle) }

    static func mcpRemoveWorkspace(_ name: String) -> String {
        String(localized: "settings.agents.mcpRemoveWorkspace \(name)", bundle: bundle)
    }

    static var mcpAddService: String { String(localized: "settings.agents.mcpAddService", bundle: bundle) }
    static var mcpServiceName: String { String(localized: "settings.agents.mcpServiceName", bundle: bundle) }
    static var mcpServiceNameHelp: String { String(localized: "settings.agents.mcpServiceNameHelp", bundle: bundle) }
    static var mcpServiceNameInvalid: String { String(localized: "settings.agents.mcpServiceNameInvalid", bundle: bundle) }
    static var mcpServerNameInvalid: String { String(localized: "settings.agents.mcpServerNameInvalid", bundle: bundle) }
    static var mcpServerNameTaken: String { String(localized: "settings.agents.mcpServerNameTaken", bundle: bundle) }

    static func chatMCPSignInRequired(_ servers: String) -> String {
        String(localized: "chat.mcpSignInRequired \(servers)", bundle: bundle)
    }

    static func chatToolRunning(_ name: String) -> String {
        String(localized: "chat.toolRunning \(name)", bundle: bundle)
    }

    static func chatToolSucceeded(_ name: String) -> String {
        String(localized: "chat.toolSucceeded \(name)", bundle: bundle)
    }

    static func chatToolFailed(_ name: String) -> String {
        String(localized: "chat.toolFailed \(name)", bundle: bundle)
    }

    static func chatToolInaccessible(_ name: String) -> String {
        String(localized: "chat.toolInaccessible \(name)", bundle: bundle)
    }

    static var agentModels: String { String(localized: "settings.agents.models", bundle: bundle) }
    static var agentModelDetails: String { String(localized: "settings.agents.modelDetails", bundle: bundle) }
    static var agentModelID: String { String(localized: "settings.agents.modelID", bundle: bundle) }
    static var agentModelAPI: String { String(localized: "settings.agents.modelAPI", bundle: bundle) }
    static var agentModelEndpoint: String { String(localized: "settings.agents.modelEndpoint", bundle: bundle) }
    static var agentModelContextWindow: String { String(localized: "settings.agents.modelContextWindow", bundle: bundle) }
    static var agentModelMaxOutput: String { String(localized: "settings.agents.modelMaxOutput", bundle: bundle) }
    static var agentModelInput: String { String(localized: "settings.agents.modelInput", bundle: bundle) }
    static var agentModelReasoning: String { String(localized: "settings.agents.modelReasoning", bundle: bundle) }
    static var agentModelReasoningNone: String { String(localized: "settings.agents.modelReasoningNone", bundle: bundle) }
    static var agentModelPrice: String { String(localized: "settings.agents.modelPrice", bundle: bundle) }

    static func agentModelTokens(_ count: String) -> String {
        String(localized: "settings.agents.modelTokens \(count)", bundle: bundle)
    }

    /// USD per million tokens: input, output, cache read, and cache write.
    static func agentModelPriceValue(_ input: String, _ output: String, _ cacheRead: String, _ cacheWrite: String) -> String {
        String(localized: "settings.agents.modelPriceValue \(input) \(output) \(cacheRead) \(cacheWrite)", bundle: bundle)
    }

    static func agentModelPriceTier(_ count: String) -> String {
        String(localized: "settings.agents.modelPriceTier \(count)", bundle: bundle)
    }

    static var agentRuntime: String { String(localized: "settings.agents.runtime", bundle: bundle) }
    static var agentEnvironment: String { String(localized: "settings.agents.environment", bundle: bundle) }
    static var agentAddVariable: String { String(localized: "settings.agents.addVariable", bundle: bundle) }
    static var agentVariableName: String { String(localized: "settings.agents.variableName", bundle: bundle) }
    static var agentVariableValue: String { String(localized: "settings.agents.variableValue", bundle: bundle) }
    static var agentSecretStored: String { String(localized: "settings.agents.secretStored", bundle: bundle) }
    static var agentVariableMakeSecret: String { String(localized: "settings.agents.variableMakeSecret", bundle: bundle) }
    static var agentVariableMakePlain: String { String(localized: "settings.agents.variableMakePlain", bundle: bundle) }
    static var agentVariableNameInvalid: String { String(localized: "settings.agents.variableNameInvalid", bundle: bundle) }
    static var agentProviders: String { String(localized: "settings.agents.providers", bundle: bundle) }
    static var agentProviderModels: String { String(localized: "settings.agents.providerModels", bundle: bundle) }
    static var agentProviderStorage: String { String(localized: "settings.agents.providerStorage", bundle: bundle) }

    static var mcpAccountSignInRequired: String { String(localized: "settings.agents.mcpAccountSignInRequired", bundle: bundle) }

    static var addProvider: String { String(localized: "settings.agents.addProvider", bundle: bundle) }
    static var addProviderTitle: String { String(localized: "settings.agents.addProviderTitle", bundle: bundle) }
    static var agentProvidersEmpty: String { String(localized: "settings.agents.providersEmpty", bundle: bundle) }
    static var signInAgain: String { String(localized: "settings.agents.signInAgain", bundle: bundle) }
    static var providerRegistered: String { String(localized: "settings.providers.registered", bundle: bundle) }
    static var registeredProviderSignInAgainHint: String { String(localized: "settings.providers.registeredSignInAgainHint", bundle: bundle) }
    static var mcpServiceSignedIn: String { String(localized: "settings.agents.mcpServiceSignedIn", bundle: bundle) }
    static var mcpServiceSignInRequired: String { String(localized: "settings.agents.mcpServiceSignInRequired", bundle: bundle) }
    static var mcpServiceSignInUnknown: String { String(localized: "settings.agents.mcpServiceSignInUnknown", bundle: bundle) }

    static var mcpSearchPrompt: String { String(localized: "settings.agents.mcpSearchPrompt", bundle: bundle) }
    static var mcpDirectSection: String { String(localized: "settings.agents.mcpDirectSection", bundle: bundle) }
    static var mcpDirectAddHelp: String { String(localized: "settings.agents.mcpDirectAddHelp", bundle: bundle) }
    static var mcpDirectInputMode: String { String(localized: "settings.agents.mcpDirectInputMode", bundle: bundle) }
    static var mcpDirectForm: String { String(localized: "settings.agents.mcpDirectForm", bundle: bundle) }
    static var mcpDirectURL: String { String(localized: "settings.agents.mcpDirectURL", bundle: bundle) }
    static var mcpDirectArgument: String { String(localized: "settings.agents.mcpDirectArgument", bundle: bundle) }
    static var mcpDirectJSONHelp: String { String(localized: "settings.agents.mcpDirectJSONHelp", bundle: bundle) }
    static var mcpDirectJSONTooLarge: String { String(localized: "settings.agents.mcpDirectJSONTooLarge", bundle: bundle) }
    static var mcpDirectJSONInvalid: String { String(localized: "settings.agents.mcpDirectJSONInvalid", bundle: bundle) }
    static var mcpDirectJSONNameMismatch: String { String(localized: "settings.agents.mcpDirectJSONNameMismatch", bundle: bundle) }
    static var mcpDirectName: String { String(localized: "settings.agents.mcpDirectName", bundle: bundle) }
    static var mcpDirectTransport: String { String(localized: "settings.agents.mcpDirectTransport", bundle: bundle) }
    static var mcpDirectCommand: String { String(localized: "settings.agents.mcpDirectCommand", bundle: bundle) }
    static var mcpDirectArguments: String { String(localized: "settings.agents.mcpDirectArguments", bundle: bundle) }
    static var mcpDirectEnvironment: String { String(localized: "settings.agents.mcpDirectEnvironment", bundle: bundle) }
    static var mcpDirectHeaders: String { String(localized: "settings.agents.mcpDirectHeaders", bundle: bundle) }
    static var mcpDirectHelp: String { String(localized: "settings.agents.mcpDirectHelp", bundle: bundle) }
    static var mcpDirectPairKey: String { String(localized: "settings.agents.mcpDirectPairKey", bundle: bundle) }
    static var mcpDirectPairValue: String { String(localized: "settings.agents.mcpDirectPairValue", bundle: bundle) }
    static var mcpDirectPairsInvalid: String { String(localized: "settings.agents.mcpDirectPairsInvalid", bundle: bundle) }
    static var mcpDirectCommandRequired: String { String(localized: "settings.agents.mcpDirectCommandRequired", bundle: bundle) }
    static var mcpDirectURLInvalid: String { String(localized: "settings.agents.mcpDirectURLInvalid", bundle: bundle) }
    static var mcpNoProviders: String { String(localized: "settings.agents.mcpNoProviders", bundle: bundle) }
    static var mcpProviderSignInRequired: String { String(localized: "settings.agents.mcpProviderSignInRequired", bundle: bundle) }
    static var mcpWorkspaceIsAccount: String { String(localized: "settings.agents.mcpWorkspaceIsAccount", bundle: bundle) }

    /// MCP services or models turned on.
    static func agentEnabledCount(_ count: Int) -> String {
        String(localized: "settings.agents.enabledCount \(count)", bundle: bundle)
    }

    static func mcpServiceWithServerName(_ service: String, _ name: String) -> String {
        String(localized: "settings.agents.mcpServiceWithServerName \(service) \(name)", bundle: bundle)
    }

    static var mcpNameConflictTitle: String { String(localized: "settings.agents.mcpNameConflictTitle", bundle: bundle) }
    static var mcpNameConflictReplace: String { String(localized: "settings.agents.mcpNameConflictReplace", bundle: bundle) }
    static var mcpNameConflictChoice: String { String(localized: "settings.agents.mcpNameConflictChoice", bundle: bundle) }
    static var mcpNameConflictAlias: String { String(localized: "settings.agents.mcpNameConflictAlias", bundle: bundle) }

    static func mcpNameConflictMessage(_ name: String, _ place: String) -> String {
        String(localized: "settings.agents.mcpNameConflictMessage \(name) \(place)", bundle: bundle)
    }

    static func omnigentConflictMessage(_ place: String) -> String {
        String(localized: "settings.agents.omnigent.conflictMessage \(place)", bundle: bundle)
    }

    static func unityGatewayHost(_ host: String) -> String {
        String(localized: "settings.agents.unityGatewayHost \(host)", bundle: bundle)
    }

    static var agentMCPs: String { String(localized: "settings.agents.mcps", bundle: bundle) }
    static var piCommandInUse: String { String(localized: "settings.agents.piCommandInUse", bundle: bundle) }
    static var agentSkills: String { String(localized: "settings.agents.skills", bundle: bundle) }
    static var agentSkillsEmpty: String { String(localized: "settings.agents.skills.empty", bundle: bundle) }
    static var agentSkillsHelp: String { String(localized: "settings.agents.skills.help", bundle: bundle) }
    static var agentSkillOpenFolder: String { String(localized: "settings.agents.skills.openFolder", bundle: bundle) }
    static var agentSkillDetails: String { String(localized: "settings.agents.skills.details", bundle: bundle) }
    static var agentSkillOpenFolderFailed: String { String(localized: "settings.agents.skills.openFolderFailed", bundle: bundle) }
    static var agentSkillContentUnavailable: String { String(localized: "settings.agents.skills.contentUnavailable", bundle: bundle) }
    static var agentSkillsPathConflict: String { String(localized: "settings.agents.skills.pathConflict", bundle: bundle) }
    static var agentFileAccessBuiltIn: String { String(localized: "settings.agents.fileAccess.builtIn", bundle: bundle) }
    static var agentFileAccessDahliaData: String { String(localized: "settings.agents.fileAccess.dahliaData", bundle: bundle) }
    static var agentFileAccessDahliaDataHelp: String { String(localized: "settings.agents.fileAccess.dahliaDataHelp", bundle: bundle) }
    static var agentFileAccessSystemFolders: String { String(localized: "settings.agents.fileAccess.systemFolders", bundle: bundle) }
    static var agentFileAccessBuiltInHelp: String { String(localized: "settings.agents.fileAccess.builtInHelp", bundle: bundle) }
    static var agentSecurity: String { String(localized: "settings.agents.security", bundle: bundle) }
    static var agentFileAccess: String { String(localized: "settings.agents.fileAccess", bundle: bundle) }
    static var agentFileAccessPermission: String { String(localized: "settings.agents.fileAccess.permission", bundle: bundle) }
    static var agentFileAccessReadOnly: String { String(localized: "settings.agents.fileAccess.readOnly", bundle: bundle) }
    static var agentFileAccessReadWrite: String { String(localized: "settings.agents.fileAccess.readWrite", bundle: bundle) }
    static var agentFileAccessAdd: String { String(localized: "settings.agents.fileAccess.add", bundle: bundle) }
    static var agentFileAccessRemove: String { String(localized: "settings.agents.fileAccess.remove", bundle: bundle) }
    static var agentFileAccessDefaults: String { String(localized: "settings.agents.fileAccess.defaults", bundle: bundle) }
    static var agentFileAccessHelp: String { String(localized: "settings.agents.fileAccess.help", bundle: bundle) }
    static var agentShellStartupPathRequired: String { String(localized: "settings.agents.shellStartupPathRequired", bundle: bundle) }
    static var agentFileAccessChanged: String { String(localized: "settings.agents.fileAccess.changed", bundle: bundle) }
    static var agentFileAccessNotAllowed: String { String(localized: "settings.agents.fileAccess.notAllowed", bundle: bundle) }
    static var agentWorkingDirectory: String { String(localized: "settings.agents.workingDirectory", bundle: bundle) }
    static var agentWorkingDirectoryHelp: String { String(localized: "settings.agents.workingDirectory.help", bundle: bundle) }
    static var agentWorkingDirectoryNotAllowed: String { String(localized: "settings.agents.workingDirectory.notAllowed", bundle: bundle) }
    static var piCommandNotFound: String { String(
        localized: "Pi was not found on PATH. You can install Dahlia-managed Pi from Settings.",
        bundle: bundle
    ) }
    static var piNotInstalled: String { String(localized: "settings.agents.piNotInstalled", bundle: bundle) }
    static var installPi: String { String(localized: "settings.agents.installPi", bundle: bundle) }
    static var updatePi: String { String(localized: "settings.agents.updatePi", bundle: bundle) }
    static var useManagedPi: String { String(localized: "settings.agents.useManagedPi", bundle: bundle) }
    static func piInstalledVersion(_ version: String) -> String { String(
        localized: "Pi \(version) installed by Dahlia",
        bundle: bundle
    ) }
    static func piInstalled(_ version: String) -> String { String(localized: "Installed Pi \(version).", bundle: bundle) }
    static func piUpToDate(_ version: String) -> String { String(
        localized: "Pi \(version) is the latest version.",
        bundle: bundle
    ) }
    static func piInstallFailed(_ stage: String, _ reason: String) -> String { String(
        localized: "Pi installation failed — \(stage): \(reason)",
        bundle: bundle
    ) }
    static var piInstallReleaseStage: String { String(localized: "Release information", bundle: bundle) }
    static var piInstallDownloadStage: String { String(localized: "Download", bundle: bundle) }
    static var piInstallVerificationStage: String { String(localized: "Verification", bundle: bundle) }
    static var piInstallExtractionStage: String { String(localized: "Extraction", bundle: bundle) }
    static var piInstallActivationStage: String { String(localized: "Installation activation", bundle: bundle) }
    static var piInstallHTTPFailed: String { String(localized: "GitHub returned an error. Try again later.", bundle: bundle) }
    static var piInstallRateLimited: String { String(
        localized: "GitHub has limited requests from this network. Wait before trying again, or use another network.",
        bundle: bundle
    ) }
    static var piInstallInvalidResponse: String { String(
        localized: "The server returned an unexpected response. Try again later.",
        bundle: bundle
    ) }
    static var piInstallInvalidRelease: String { String(localized: "The Pi release information is invalid. Try again later.", bundle: bundle) }
    static var piRegistry: String { String(localized: "settings.agents.piRegistry", bundle: bundle) }
    static var piRegistrySettings: String { String(localized: "settings.agents.piRegistry.settings", bundle: bundle) }
    static var piRegistryDefault: String { String(localized: "settings.agents.piRegistry.default", bundle: bundle) }
    static var piRegistryHelp: String { String(localized: "settings.agents.piRegistry.help", bundle: bundle) }
    static var piInstallInvalidRegistry: String { String(localized: "settings.agents.piRegistry.invalid", bundle: bundle) }
    static var piInstallPackageFailed: String { String(localized: "settings.agents.piPackageFailed", bundle: bundle) }
    static var piInstallChecksumMismatch: String { String(
        localized: "The downloaded file failed SHA-256 verification. Download it again; if this continues, check your network.",
        bundle: bundle
    ) }
    static var piInstallExtractionFailed: String { String(
        localized: "The downloaded archive could not be extracted. Check available disk space and try again.",
        bundle: bundle
    ) }
    static var piInstallExecutableMissing: String { String(
        localized: "The extracted archive has no executable Pi. Try downloading it again.",
        bundle: bundle
    ) }
    static var piInstallNetworkTimeout: String { String(
        localized: "The request timed out. Check your network connection and try again.",
        bundle: bundle
    ) }
    static var piInstallNetworkOffline: String { String(
        localized: "There is no internet connection. Connect to the internet and try again.",
        bundle: bundle
    ) }
    static var piInstallNetworkTLS: String { String(
        localized: "A secure connection could not be established. Check your network and certificate settings.",
        bundle: bundle
    ) }
    static var piInstallNetworkFailed: String { String(
        localized: "A network connection failed. Check your network or proxy settings and try again.",
        bundle: bundle
    ) }
    static var piInstallFileSystemFailed: String { String(
        localized: "A file could not be read or saved. Check disk space and installation-folder permissions.",
        bundle: bundle
    ) }
    static func piExecutableNotFound(_ path: String) -> String { String(
        localized: "No executable Pi at \(path). Install Pi in Settings > Agent > Advanced Settings.",
        bundle: bundle
    ) }
    static var signedIn: String { String(localized: "Signed in", bundle: bundle) }
    static var cancelSignIn: String { String(localized: "Cancel Sign-In", bundle: bundle) }
    static var signOut: String { String(localized: "Sign Out", bundle: bundle) }
    static var databricksProfileRequired: String { String(localized: "Connect a Databricks workspace.", bundle: bundle) }
    static var databricksWorkspaceURLInvalid: String { String(
        localized: "Enter a valid HTTPS Databricks workspace root URL.",
        bundle: bundle
    ) }
    static var workspaceURL: String { String(localized: "settings.agents.workspaceURL", bundle: bundle) }
    static var databricksWorkspaceURLPlaceholder: String { String(
        localized: "https://your-workspace.cloud.databricks.com",
        bundle: bundle
    ) }
    static func piConfigurationUpdateFailed(_ detail: String) -> String { String(
        localized: "Could not update the Pi configuration: \(detail)",
        bundle: bundle
    ) }
    static var aiAccountConfigurationNotReady: String { String(
        localized: "The selected AI account is not ready. Open Accounts and Workspaces in Settings and finish its configuration.",
        bundle: bundle
    ) }
    static var piNoModels: String { String(localized: "Pi returned no available models. Try again.", bundle: bundle) }
    static var fallbackModel: String { String(localized: "Fallback Model", bundle: bundle) }
    static var fallbackModelDescription: String { String(
        localized: "Try this model once if generation fails or returns an invalid response. None disables fallback.",
        bundle: bundle
    ) }
}
