import Foundation

/// App-owned preferences stored together in `agents.settingsJSON`. SOUL.md remains the user's guidance.
package struct AgentSettings: Codable, Equatable, Sendable {
    package var language: String?
    package var intakeModel: String?
    package var intakeEffort: String?
    package var unattendedModel: String?
    package var unattendedEffort: String?
    package var smartRouting = true
    package var workerApprovalMethod = ChatApprovalMethod.autoReview
    package var workerDeniedTools: [String] = []

    package var intakeChoice: (model: String, effort: String?)? { intakeModel?.nilIfBlank.map { ($0, intakeEffort?.nilIfBlank) } }
    package var unattendedChoice: (model: String, effort: String?)? { unattendedModel?.nilIfBlank.map { ($0, unattendedEffort?.nilIfBlank) } }
    package init(
        language: String? = nil,
        intakeModel: String? = nil,
        intakeEffort: String? = nil,
        unattendedModel: String? = nil,
        unattendedEffort: String? = nil,
        smartRouting: Bool = true,
        workerApprovalMethod: ChatApprovalMethod = ChatApprovalMethod.autoReview,
        workerDeniedTools: [String] = []
    ) {
        self.language = language
        self.intakeModel = intakeModel
        self.intakeEffort = intakeEffort
        self.unattendedModel = unattendedModel
        self.unattendedEffort = unattendedEffort
        self.smartRouting = smartRouting
        self.workerApprovalMethod = workerApprovalMethod
        self.workerDeniedTools = workerDeniedTools
    }
}

package extension AgentSettings {
    /// Missing keys use the same defaults as a newly created agent.
    init(from decoder: any Decoder) throws {
        self.init()
        let values = try decoder.container(keyedBy: CodingKeys.self)
        language = try values.decodeIfPresent(String.self, forKey: .language)
        intakeModel = try values.decodeIfPresent(String.self, forKey: .intakeModel)
        intakeEffort = try values.decodeIfPresent(String.self, forKey: .intakeEffort)
        unattendedModel = try values.decodeIfPresent(String.self, forKey: .unattendedModel)
        unattendedEffort = try values.decodeIfPresent(String.self, forKey: .unattendedEffort)
        smartRouting = try values.decodeIfPresent(Bool.self, forKey: .smartRouting) ?? smartRouting
        if values.contains(.workerApprovalMethod) {
            workerApprovalMethod = try values.decode(ChatApprovalMethod.self, forKey: .workerApprovalMethod)
        }
        if values.contains(.workerDeniedTools) {
            workerDeniedTools = try values.decode([String].self, forKey: .workerDeniedTools)
        }
    }
}
