import Foundation

/// App-owned preferences stored together in `agents.settingsJSON`. SOUL.md remains the user's guidance.
struct AgentSettings: Codable, Equatable, Sendable {
    enum ModelUse: Sendable { case intake, unattended }

    var language: String?
    var intakeModel: String?
    var intakeEffort: String?
    var unattendedModel: String?
    var unattendedEffort: String?
    var smartRouting = true
    var workerApprovalMethod = ChatApprovalMethod.autoReview
    var workerDeniedTools: [String] = []

    var intakeChoice: (model: String, effort: String?)? { intakeModel?.nilIfBlank.map { ($0, intakeEffort?.nilIfBlank) } }
    var unattendedChoice: (model: String, effort: String?)? { unattendedModel?.nilIfBlank.map { ($0, unattendedEffort?.nilIfBlank) } }
}

extension AgentSettings {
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
        workerApprovalMethod = try values.decodeIfPresent(ChatApprovalMethod.self, forKey: .workerApprovalMethod) ?? workerApprovalMethod
        workerDeniedTools = try values.decodeIfPresent([String].self, forKey: .workerDeniedTools) ?? workerDeniedTools
    }
}
