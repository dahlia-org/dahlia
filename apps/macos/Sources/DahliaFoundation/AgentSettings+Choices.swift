import Foundation

package extension AgentSettings {
    enum ModelUse: Equatable, Sendable { case intake, unattended }

    struct ModelChoice: Equatable, Sendable {
        package let model: String
        package let effort: String
        package init(model: String, effort: String) { self.model = model
            self.effort = effort
        }
    }

    func modelChoice(for use: ModelUse) -> ModelChoice {
        switch use {
        case .intake: ModelChoice(model: intakeModel ?? "", effort: intakeEffort ?? "")
        case .unattended: ModelChoice(model: unattendedModel ?? "", effort: unattendedEffort ?? "")
        }
    }

    mutating func setModelChoice(_ choice: ModelChoice, for use: ModelUse) {
        switch use {
        case .intake: (intakeModel, intakeEffort) = (choice.model.nilIfBlank, choice.effort.nilIfBlank)
        case .unattended: (unattendedModel, unattendedEffort) = (choice.model.nilIfBlank, choice.effort.nilIfBlank)
        }
    }

}

package struct AgentSettingsConflict: LocalizedError {
    package init() {}
    package var errorDescription: String? { L10n.agentSettingsChanged }
}
