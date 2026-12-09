import Foundation

/// ワークスペースを表す 値。path は任意のローカル出力ディレクトリに対応する。
/// The table's account and sync columns (`accountConnectionId`, `databricksConnectionId`, `sync…`) are no longer read:
/// no workspace belongs to an account, and each launch clears them (`SingleAccountMigration`).
package struct WorkspaceRecord: Codable, Identifiable, Equatable, Sendable {
    package var id: UUID
    package var path: String?
    package var icon: String?
    package var color: String?

    package var appearance: ProjectAppearance? {
        get {
            guard icon != nil || color != nil else { return nil }
            return ProjectAppearance(
                icon: icon.flatMap(ProjectIcon.init(rawValue:)) ?? .workspace,
                color: color.flatMap(ProjectThemeColor.init(rawValue:)) ?? .neutral
            )
        }
        set {
            icon = newValue?.icon.rawValue
            color = newValue?.color.rawValue
        }
    }

    package var name: String
    package var createdAt: Date
    package var lastOpenedAt: Date
    package var localAIProvider: String = AIAccountProvider.chatGPTSubscription.rawValue
    package var databricksProfile = ""
    package var generationSettings = WorkspaceGenerationSettings()
    package var summaryModelID: String {
        get { generationSettings.local.model }
        set { generationSettings.local.model = newValue }
    }

    package var summaryReasoningEffort: String {
        get { generationSettings.local.reasoningEffort }
        set { generationSettings.local.reasoningEffort = newValue }
    }

    package var chatModelID = ""
    package var chatReasoningEffort: String = ReasoningEffortOption.defaultValue
    package var aiSettingsBackfilled = true

    package var localProvider: AIAccountProvider {
        get { AIAccountProvider(rawValue: localAIProvider) ?? .chatGPTSubscription }
        set { localAIProvider = newValue.rawValue }
    }

    /// Markdown などを出力する任意のローカルディレクトリ。
    package var url: URL? {
        path.map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    package init(
        id: UUID,
        path: String? = nil,
        icon: String? = nil,
        color: String? = nil,
        name: String,
        createdAt: Date,
        lastOpenedAt: Date,
        localAIProvider: String = AIAccountProvider.chatGPTSubscription.rawValue,
        databricksProfile: String = "",
        generationSettings: WorkspaceGenerationSettings = WorkspaceGenerationSettings(),
        chatModelID: String = "",
        chatReasoningEffort: String = ReasoningEffortOption.defaultValue,
        aiSettingsBackfilled: Bool = true
    ) {
        self.id = id
        self.path = path
        self.icon = icon
        self.color = color
        self.name = name
        self.createdAt = createdAt
        self.lastOpenedAt = lastOpenedAt
        self.localAIProvider = localAIProvider
        self.databricksProfile = databricksProfile
        self.generationSettings = generationSettings
        self.chatModelID = chatModelID
        self.chatReasoningEffort = chatReasoningEffort
        self.aiSettingsBackfilled = aiSettingsBackfilled
    }
}
