import DahliaDomain
import DahliaFoundation
import SwiftUI

package struct ChatErrorView: View {
    @Environment(MainWindowNavigation.self) private var mainWindowNavigation

    package let message: String
    package let onRetry: () -> Void
    package var onSkipAndContinue: (() -> Void)?
    package var isRetryEnabled = true

    // shortcut: runtime setup errors name their page in the text; carry a typed recovery if that wording changes.
    package var recoverySettingsCategories: [SettingsCategory] {
        if message == L10n.piCommandNotFound || message.contains(L10n.agentAdvancedSettings) {
            [.agents]
        } else {
            [.providers, .modelProvider]
        }
    }

    package var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .font(.dahliaBody)
                .foregroundStyle(.red)
            FlowLayout(spacing: 8, rowSpacing: 6) {
                Button(L10n.retry, action: onRetry)
                    .disabled(!isRetryEnabled)
                if let onSkipAndContinue {
                    Button(L10n.chatSkipAndContinue, action: onSkipAndContinue)
                }
                if recoverySettingsCategories == [.agents] {
                    Button(L10n.openAgentSettings) { mainWindowNavigation.openSettings(category: .agents) }
                } else {
                    Button(L10n.manageProviders) { mainWindowNavigation.openSettings(category: .providers) }
                    Button(L10n.openModelSettings) { mainWindowNavigation.openSettings(category: .modelProvider) }
                }
            }
            .controlSize(.small)
        }
        .padding(.horizontal, ChatDesign.contentHorizontalPadding)
        .padding(.vertical, 6)
    }

}
