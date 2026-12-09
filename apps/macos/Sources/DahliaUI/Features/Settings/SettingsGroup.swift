import DahliaDomain
import DahliaFoundation
import Foundation

/// サイドバーで設定項目をユーザーの目的別にまとめるグループ。
package enum SettingsGroup: CaseIterable, Identifiable {
    /// Sign-ins that models, connectors, calendars, storage, and backups all choose among, so they sit above every group that uses them,
    /// with the cloud storage those sign-ins provide.
    case accounts
    case app
    case meetings
    case data
    case agent
    case developer

    package var id: Self { self }

    package var label: String {
        switch self {
        case .accounts: L10n.accountsSettingsGroup
        case .app: L10n.thisMac
        case .meetings: L10n.meetings
        case .data: L10n.dataSettingsGroup
        case .agent: L10n.agentSettingsGroup
        case .developer: L10n.developerSettingsGroup
        }
    }

    package var categories: [SettingsCategory] {
        switch self {
        case .accounts: [.profile, .providers, .storage]
        case .app: [.general, .appearance, .permissions]
        case .meetings: [.meetings, .calendar, .meetingLinks]
        case .data: [.workspace, .backups, .search, .tracing]
        case .agent: [.modelProvider, .mcp, .skills, .memory, .agents]
        case .developer: [.dahliaMCP, .audioDiagnostics]
        }
    }
}
