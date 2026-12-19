import DahliaAI
import DahliaDomain
import DahliaFoundation
import SwiftUI

package struct MemorySettingsView: View {
    @Environment(PiApplicationServices.self) private var pi
    package var body: some View {
        AgentMemorySettingsView(pi: pi)
    }
}

package struct AgentMemorySettingsView: View {
    private let pi: PiApplicationServices
    @Preference private var memoryEnabled: Bool
    @Preference private var memoryReview: Bool
    @State private var models: [AIModel] = []

    package init(pi: PiApplicationServices) {
        self.pi = pi
        let key = AppAccount.key
        _memoryEnabled = Preference(wrappedValue: true, PreferenceKey(AgentLearningSettings.memoryKey(key)))
        // Starts from the single review switch that skill and memory organization replaced.
        _memoryReview = Preference(
            wrappedValue: AgentLearningSettings.legacyReviewEnabled(key, defaults: pi.runtime.preferences),
            PreferenceKey(AgentLearningSettings.memoryReviewKey(key))
        )
    }

    package var body: some View {
        Form {
            Section {
                SettingsInfoToggle(title: L10n.agentMemoryEnabled, help: L10n.agentLearningDefaultHelp, isOn: $memoryEnabled)
                SettingsInfoToggle(title: L10n.agentMemoryReviewEnabled, help: L10n.agentMemoryReviewHelp, isOn: $memoryReview)
                    .disabled(!memoryEnabled)
                AgentReviewModelRows(kind: .memory, models: models, preferences: pi.runtime.preferences)
                    .disabled(!memoryEnabled || !memoryReview)
            }
        }
        .formStyle(.grouped).toggleStyle(.dahliaSwitch)
        .font(.dahliaBody)
        .task {
            models = await (try? pi.runtime.models(forceRefresh: false))?.filter { !$0.hidden } ?? []
        }
    }
}
