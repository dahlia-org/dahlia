import DahliaFoundation

/// Raw values are persisted between launches; 0 (workspace) and 6 (account) were removed steps and restore as the first step.
package enum SetupTourStep: Int, CaseIterable, Identifiable {
    case workingLanguages = 1
    case permissions = 2
    case modelProvider = 3
    case calendar = 4
    case completion = 5
    case pi = 7

    package static let allCases: [Self] = [
        .pi,
        .modelProvider,
        .workingLanguages,
        .permissions,
        .calendar,
        .completion,
    ]

    package var id: Self { self }

    package var title: String {
        switch self {
        case .pi: L10n.installPi
        case .workingLanguages: L10n.workingLanguages
        case .permissions: L10n.permissions
        case .modelProvider: L10n.modelProvider
        case .calendar: L10n.calendarSetupTitle
        case .completion: L10n.setupComplete
        }
    }

    package var description: String {
        switch self {
        case .pi: L10n.piSetupDescription
        case .workingLanguages: L10n.workingLanguagesSetupDescription
        case .permissions: L10n.audioPermissionSetupDescription
        case .modelProvider: L10n.modelProviderSetupDescription
        case .calendar: L10n.calendarSetupDescription
        case .completion: L10n.setupCompletionDescription
        }
    }
}
