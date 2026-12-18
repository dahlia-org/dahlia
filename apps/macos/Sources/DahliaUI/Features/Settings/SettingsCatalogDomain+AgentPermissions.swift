import DahliaDomain
import DahliaFoundation

@MainActor
extension SettingsCatalogDomain {
    static var agentWorkspaceScope: Self {
        Self(
            id: "agent.workspaceScope", scope: .agent, name: "Workspace and worker folder",
            detail: "Fixed at creation. A legacy agent uses all workspaces and the chat working folder.",
            location: "The agent's panel → Settings", page: nil, kind: .summary, defaultValue: nil,
            rule: .permission, applies: SettingsCatalog.now, title: { L10n.workspace }, access: .agent(read: { settings in
                .object([
                    "workspace": .string(settings.workspaceScope?.workspaceID.map { TypeID.encode($0, as: .workspace) } ?? "all"),
                    "relativePath": .string(settings.workspaceScope?.path ?? "."),
                ])
            }, write: nil)
        )
    }

    static func agentPermission(_ id: String, _ name: String, read: @escaping @Sendable (AgentSettings) -> JSONValue) -> Self {
        Self(
            id: id, scope: .agent, name: name, detail: name + ".", location: "The agent's panel → Settings",
            page: nil, kind: .summary, defaultValue: nil, rule: .permission, applies: SettingsCatalog.nextAgentTurn,
            title: { L10n.agentAdvancedSettings }, access: .agent(read: read, write: nil)
        )
    }
}
