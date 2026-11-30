import Foundation

/// サイドバーで設定項目をユーザーの目的別にまとめるグループ。
enum SettingsGroup: CaseIterable, Identifiable {
    /// Sign-ins that models, connectors, calendars, storage, and backups all choose among, so they sit above every group that uses them,
    /// with the cloud storage those sign-ins provide.
    case accounts
    case app
    case meetings
    case data
    case agent
    case developer

    var id: Self { self }

    var label: String {
        switch self {
        case .accounts: L10n.accountsSettingsGroup
        case .app: L10n.thisMac
        case .meetings: L10n.meetings
        case .data: L10n.dataSettingsGroup
        case .agent: L10n.agentSettingsGroup
        case .developer: L10n.developerSettingsGroup
        }
    }

    var categories: [SettingsCategory] {
        switch self {
        case .accounts: [.providers, .storage]
        case .app: [.general, .appearance, .permissions]
        case .meetings: [.meetings, .calendar, .meetingLinks]
        case .data: [.workspace, .backups, .search, .tracing]
        case .agent: [.modelProvider, .mcp, .skills, .profile, .memory, .schedules, .agents]
        case .developer: [.dahliaMCP, .audioDiagnostics]
        }
    }
}
