package enum MeetingNotificationPresentation: String, CaseIterable, Identifiable, Sendable {
    case prominentPopup
    case systemNotification

    package nonisolated static let userDefaultsKey = "meetingNotificationPresentation"
    package nonisolated static let defaultValue: Self = .systemNotification

    package var id: String { rawValue }

    package init(storedRawValue: String) {
        self = Self(rawValue: storedRawValue) ?? .defaultValue
    }

    package var displayName: String {
        switch self {
        case .prominentPopup: L10n.prominentPopup
        case .systemNotification: L10n.macOSNotification
        }
    }
}
