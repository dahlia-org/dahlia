import DahliaDomain
import DahliaFoundation

package extension WorkspaceAISettingsLegacyValues {
    @MainActor
    init(settings: AppSettings) {
        self.init(
            chatModelID: settings.chatModelID,
            chatReasoningEffort: settings.chatReasoningEffort
        )
    }
}
