import DahliaDomain
import DahliaFoundation
import Foundation

package enum AgentLearningRuntimePolicy {
    package static func permitsBackgroundActivity(_ options: PiRuntimeService.LaunchOptions, defaults: PreferencesAccess) -> Bool {
        guard options.profile == .review else { return true }
        let account = AppAccount.key
        if options.environment["DAHLIA_PI_CURATOR"] == "1" { return SkillCuratorSettings.enabled(account, defaults: defaults) }
        return AgentLearningSettings.reviewEnabled(account, defaults: defaults)
            && (options.environment["DAHLIA_PI_MEMORY_ENABLED"] != "1" || AgentLearningSettings.memoryReviewEnabled(account, defaults: defaults))
    }

    /// Pick once from this account's catalog, then persist it. A later chat-model change cannot affect the selection.
    @discardableResult
    package static func prepareReviewModel(
        _ account: String,
        kind: AgentLearningSettings.ReviewKind,
        models: [AIModel],
        defaults: PreferencesAccess,
        directory: ProviderAccountDirectory = ProviderAccountDirectory()
    ) -> String? {
        let saved = AgentLearningSettings.reviewModel(account, kind: kind, defaults: defaults)
        if !saved.isEmpty { return saved }
        let visible = models.filter { !$0.hidden }
        let selected = PiRuntimeService.ownProvidersFirst(visible, directory: directory) { candidates in
            ["claude-haiku-5-5", "gpt-6-luna"].lazy.compactMap { PiRuntimeService.matchingModel($0, in: candidates, directory: directory) }
                .first ?? candidates.first
        }
        guard let selected else { return nil }
        defaults.set(selected.model, for: PreferenceKey(AgentLearningSettings.reviewModelKey(account, kind: kind)))
        return selected.model
    }

}
