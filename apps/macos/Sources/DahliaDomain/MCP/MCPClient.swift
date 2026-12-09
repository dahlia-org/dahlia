import DahliaFoundation

package enum MCPClient: String, CaseIterable, Identifiable {
    case claude
    case codex
    case mcpJSON

    package var id: String { rawValue }

    package var displayName: String {
        switch self {
        case .codex:
            L10n.codexCLI
        case .claude:
            L10n.claudeCode
        case .mcpJSON:
            L10n.mcpOtherApps
        }
    }

    package var registrationCommandPrefix: String? {
        switch self {
        case .codex:
            "codex mcp add dahlia --"
        case .claude:
            "claude mcp add --scope user dahlia --"
        case .mcpJSON:
            nil
        }
    }

    package var removalCommand: String? {
        switch self {
        case .codex:
            "codex mcp remove dahlia"
        case .claude:
            "claude mcp remove --scope user dahlia"
        case .mcpJSON:
            nil
        }
    }
}
