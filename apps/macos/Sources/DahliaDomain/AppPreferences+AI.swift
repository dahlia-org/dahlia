import DahliaFoundation
import Foundation

package extension AppPreferences {

    // MARK: - LLM 設定

    var aiAccountProviderRawValue: String {
        get { preferences.value(for: PreferenceKeys.aiAccountProviderRawValue, default: AIAccountProvider.chatGPTSubscription.rawValue) }
        set { preferences.set(newValue, for: PreferenceKeys.aiAccountProviderRawValue) }
    }

    var configuredAIAccountProviderRawValue: String {
        get { preferences.value(for: PreferenceKeys.configuredAIAccountProviderRawValue, default: AIAccountProvider.chatGPTSubscription.rawValue) }
        set { preferences.set(newValue, for: PreferenceKeys.configuredAIAccountProviderRawValue) }
    }

    var aiDatabricksProfile: String {
        get { preferences.value(for: PreferenceKeys.aiDatabricksProfile, default: "") }
        set { preferences.set(newValue, for: PreferenceKeys.aiDatabricksProfile) }
    }

    var configuredAIDatabricksProfile: String {
        get { preferences.value(for: PreferenceKeys.configuredAIDatabricksProfile, default: "") }
        set { preferences.set(newValue, for: PreferenceKeys.configuredAIDatabricksProfile) }
    }

    var chatModelID: String {
        get { preferences.value(for: PreferenceKeys.chatModelID, default: "") }
        set { preferences.set(newValue, for: PreferenceKeys.chatModelID) }
    }

    var chatReasoningEffort: String {
        get { preferences.value(for: PreferenceKeys.chatReasoningEffort, default: ReasoningEffortOption.defaultValue) }
        set { preferences.set(newValue, for: PreferenceKeys.chatReasoningEffort) }
    }

    var aiAccountProvider: AIAccountProvider {
        get { AIAccountProvider(rawValue: aiAccountProviderRawValue) ?? .chatGPTSubscription }
        set {
            guard aiAccountProviderRawValue != newValue.rawValue else { return }
            aiDatabricksProfile = ""
            aiAccountProviderRawValue = newValue.rawValue
        }
    }

    var isAIAccountConfigurationCurrent: Bool {
        configuredAIAccountProvider != nil
    }

    var configuredAIAccountProvider: AIAccountProvider? {
        Self.configuredAIAccountProvider(
            selectedProviderRawValue: aiAccountProviderRawValue,
            selectedDatabricksProfile: aiDatabricksProfile,
            configuredProviderRawValue: configuredAIAccountProviderRawValue,
            configuredDatabricksProfile: configuredAIDatabricksProfile
        )
    }

    nonisolated static func configuredAIAccountProvider(
        selectedProviderRawValue: String,
        selectedDatabricksProfile: String,
        configuredProviderRawValue: String,
        configuredDatabricksProfile: String
    ) -> AIAccountProvider? {
        guard let selectedProvider = AIAccountProvider(rawValue: selectedProviderRawValue),
              configuredProviderRawValue == selectedProvider.rawValue,
              selectedProvider != .databricks || configuredDatabricksProfile == selectedDatabricksProfile
        else {
            return nil
        }
        return selectedProvider
    }

    func invalidateAIAccountConfiguration() {
        configuredAIAccountProviderRawValue = ""
        configuredAIDatabricksProfile = ""
    }

    func markAIAccountConfigurationCurrent(
        provider: AIAccountProvider,
        databricksProfile: String
    ) {
        configuredAIAccountProviderRawValue = provider.rawValue
        configuredAIDatabricksProfile = provider == .databricks ? databricksProfile : ""
    }

    func selectAIAccountProvider(_ provider: AIAccountProvider) {
        aiAccountProviderRawValue = provider.rawValue
    }

    var llmSummaryPrompt: String {
        get { preferences.value(for: PreferenceKeys.llmSummaryPrompt, default: Self.defaultSummaryPrompt) }
        set { preferences.set(newValue, for: PreferenceKeys.llmSummaryPrompt) }
    }

    var selectedInstructionIDRawValue: String {
        get { preferences.value(for: PreferenceKeys.selectedInstructionIDRawValue, default: Self.autoInstructionRawValue) }
        set { preferences.set(newValue, for: PreferenceKeys.selectedInstructionIDRawValue) }
    }

    var selectedInstructionID: UUID? {
        get { UUID(uuidString: selectedInstructionIDRawValue) }
        set { selectedInstructionIDRawValue = newValue?.uuidString ?? Self.autoInstructionRawValue }
    }

    /// Auto モードを示す instruction 選択値（空文字列）。
    nonisolated static let autoInstructionRawValue = ""

    /// プリセットテンプレート名と内容のマッピング（Output Format セクションのみ）。
    nonisolated static let presetTemplates: [String: String] = [
        "customer_meeting": customerMeetingOutputFormat,
    ]

}
