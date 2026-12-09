import DahliaFoundation

/// The sidebar menu button the user picked; it decides what the sidebar lists.
package enum MainSidebarTab: CaseIterable {
    case meetings
    case projects
    case chat

    package var title: String {
        switch self {
        case .meetings: L10n.meetings
        case .projects: L10n.projects
        case .chat: L10n.chat
        }
    }

    package var systemImage: String {
        switch self {
        case .meetings: "calendar"
        case .projects: "folder"
        case .chat: "message"
        }
    }

    package var shortcutKey: Character {
        switch self {
        case .meetings: "1"
        case .projects: "2"
        case .chat: "3"
        }
    }
}
