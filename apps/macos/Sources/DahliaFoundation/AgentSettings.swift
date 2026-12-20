import Foundation

/// App-owned preferences stored together in `agents.settingsJSON`. SOUL.md remains the user's guidance.
package struct AgentSettings: Codable, Equatable, Sendable {
    package struct WorkspaceScope: Codable, Equatable, Sendable {
        package static let all = Self()
        package let workspaceID: UUID?
        package let workspaceFolder: String
        package let analyzesAccounts: Bool

        package var pathComponents: [String] { ["Workspaces", workspaceFolder] }
        package var path: String { pathComponents.joined(separator: "/") }

        private init() {
            workspaceID = nil
            workspaceFolder = "__all__"
            analyzesAccounts = false
        }

        package init?(workspaceID: UUID?, workspaceFolder: String, analyzesAccounts: Bool = false) {
            if workspaceID == nil {
                guard workspaceFolder == Self.all.workspaceFolder, !analyzesAccounts else { return nil }
            } else if workspaceFolder.lowercased() == Self.all.workspaceFolder { return nil }
            guard !workspaceFolder.isEmpty, !workspaceFolder.hasPrefix("."), workspaceFolder.utf8.count <= 255,
                  workspaceFolder.rangeOfCharacter(from: .controlCharacters.union(.init(charactersIn: "/:\\"))) == nil else { return nil }
            self.workspaceID = workspaceID
            self.workspaceFolder = workspaceFolder
            self.analyzesAccounts = analyzesAccounts
        }
    }

    /// Local directory identity used for safe home deletion; never part of a portable definition.
    package var homeIdentity: String?
    package var packageOrigin: String?
    package var definition: AgentDefinition?
    package var packageViewFiles: [String] = []
    package var retiredPackageSourceIDs: [String] = []
    package var packageSourceIDs: [String: String] = [:]
    package var connectorBindings: [String: String] = [:]
    package var workspaceScope: WorkspaceScope?
    package var language: String?
    package var intakeModel: String?
    package var intakeEffort: String?
    package var unattendedModel: String?
    package var unattendedEffort: String?
    package var smartRouting = true
    package var workerApprovalMethod = ChatApprovalMethod.autoReview
    package var workerDeniedTools: [String] = []

    package func isPackageSourceInactive(_ source: AgentSourceRecord) -> Bool {
        guard source.kind == "mcp" else { return false }
        if retiredPackageSourceIDs.contains(source.id) { return true }
        guard let key = packageSourceIDs.first(where: { $0.value == source.id })?.key,
              let connector = definition?.automation.sources.first(where: { $0.id == key })?.connector else { return false }
        return connectorBindings[connector] != source.connectionID
    }

    package func effectivePackageSource(_ source: AgentSourceRecord) -> AgentSourceRecord {
        var source = source
        if isPackageSourceInactive(source) { source.enabled = false }
        return source
    }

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
        if let scope = try values.decodeIfPresent(WorkspaceScope.self, forKey: .workspaceScope) {
            guard WorkspaceScope(
                workspaceID: scope.workspaceID, workspaceFolder: scope.workspaceFolder, analyzesAccounts: scope.analyzesAccounts
            ) == scope else {
                throw DecodingError.dataCorruptedError(forKey: .workspaceScope, in: values, debugDescription: "Invalid agent folder")
            }
            workspaceScope = scope
        }
        packageViewFiles = try values.decodeIfPresent([String].self, forKey: .packageViewFiles) ?? []
        retiredPackageSourceIDs = try values.decodeIfPresent([String].self, forKey: .retiredPackageSourceIDs) ?? []
        packageSourceIDs = try values.decodeIfPresent([String: String].self, forKey: .packageSourceIDs) ?? [:]
        homeIdentity = try values.decodeIfPresent(String.self, forKey: .homeIdentity)
        packageOrigin = try values.decodeIfPresent(String.self, forKey: .packageOrigin)
        definition = try values.decodeIfPresent(AgentDefinition.self, forKey: .definition)
        connectorBindings = try values.decodeIfPresent([String: String].self, forKey: .connectorBindings) ?? [:]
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
