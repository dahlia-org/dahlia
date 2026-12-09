import DahliaAI
import DahliaDomain
import DahliaFoundation
import SwiftUI

/// Independent model and reasoning settings for memory or skill reviews.
package struct AgentReviewModelRows: View {
    @Environment(PiApplicationServices.self) private var pi
    package let kind: AgentLearningSettings.ReviewKind
    package let models: [AIModel]
    package let preferences: PreferencesAccess
    @Preference private var model: String
    @Preference private var effort: String

    package init(kind: AgentLearningSettings.ReviewKind, models: [AIModel], preferences: PreferencesAccess) {
        self.preferences = preferences
        self.kind = kind
        self.models = models
        _model = Preference(
            wrappedValue: preferences.withDefaults { AgentLearningSettings.reviewModel(AppAccount.key, kind: kind, defaults: $0) },
            PreferenceKey(AgentLearningSettings.reviewModelKey(AppAccount.key, kind: kind))
        )
        _effort = Preference(
            wrappedValue: preferences.withDefaults { AgentLearningSettings.reviewEffort(AppAccount.key, kind: kind, defaults: $0) },
            PreferenceKey(AgentLearningSettings.reviewEffortKey(AppAccount.key, kind: kind))
        )
    }

    package var body: some View {
        LabeledContent {
            Picker(L10n.agentReviewModel, selection: $model) {
                if model.isEmpty { Text(L10n.agentReviewModelSelect).font(.dahliaBody).tag("") }
                if !model.isEmpty, !models.contains(where: { $0.model == model }) {
                    Text(model).font(.dahliaBody).tag(model)
                }
                ForEach(models) { Text($0.displayName).font(.dahliaBody).tag($0.model) }
            }
            .labelsHidden()
        } label: {
            HStack {
                Text(L10n.agentReviewModel)
                SettingsInfoButton(help: L10n.agentReviewModelHelp)
            }
        }
        .onChange(of: models, initial: true) {
            if let selected = preferences.withDefaults({ AgentLearningRuntimePolicy.prepareReviewModel(
                AppAccount.key,
                kind: kind,
                models: models,
                defaults: $0,
                directory: pi.runtime.directory
            ) }) { model = selected }
        }
        LabeledContent(L10n.agentReviewEffort) {
            Picker(L10n.agentReviewEffort, selection: $effort) {
                ForEach(models.reasoningEfforts(for: model, keeping: effort)) { option in
                    Text(option.displayName).font(.dahliaBody).tag(option.reasoningEffort)
                }
            }
            .labelsHidden()
        }
    }
}

extension [AIModel] {
    /// The selected model's levels; with the automatic model, every level a listed model offers. A saved level that no
    /// listed model offers stays selectable instead of silently changing.
    func reasoningEfforts(for model: String, keeping current: String) -> [ReasoningEffortOption] {
        let options = first(where: { $0.model == model })?.supportedReasoningEfforts ?? flatMap(\.supportedReasoningEfforts)
        var seen: Set<String> = []
        let unique = options.filter { seen.insert($0.reasoningEffort).inserted }
        return unique.contains(where: { $0.reasoningEffort == current }) || current.isEmpty
            ? unique : unique + [ReasoningEffortOption(reasoningEffort: current, description: "")]
    }
}
