import DahliaDomain
import DahliaFoundation

@MainActor
extension SettingsCatalogDomain {
    static var agentWorkspaceScope: Self {
        Self(
            id: "agent.workspaceScope", scope: .agent, name: "Workspace scope",
            detail: "Optional scope passed to the internal Dahlia MCP at launch; all Workspaces when unset. Fixed at creation.",
            location: "The agent's panel → Settings", page: nil, kind: .summary, defaultValue: nil,
            rule: .permission, applies: SettingsCatalog.now, title: { L10n.workspace }, access: .agent(read: { settings in
                .object([
                    "workspace": .string(settings.workspaceScope?.workspaceID.map { TypeID.encode($0, as: .workspace) } ?? "all"),
                    "relativePath": .string("work"),
                ])
            }, write: nil)
        )
    }

    static func agentPermission(
        _ id: String,
        _ name: String,
        location: String = "The agent's panel → Settings",
        read: @escaping @Sendable (AgentSettings) -> JSONValue
    ) -> Self {
        Self(
            id: id, scope: .agent, name: name, detail: name + ".", location: location,
            page: nil, kind: .summary, defaultValue: nil, rule: .permission, applies: SettingsCatalog.nextAgentTurn,
            title: { L10n.agentAdvancedSettings }, access: .agent(read: read, write: nil)
        )
    }
}
