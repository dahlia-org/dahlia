import DahliaCalendar
import DahliaDomain
import DahliaFoundation
import SwiftUI

package struct MenuBarCalendarSectionView: View {
    package let agenda: MenuBarCalendarAgenda
    package let now: Date
    package let canStartRecording: Bool
    package let onJoinAndRecordEvent: (CalendarEvent) -> Void
    package let onJoinEvent: (CalendarEvent) -> Void
    package let onShowEventInCalendar: (CalendarEvent) -> Void
    /// Opens the settings page that holds what the status refers to: sources per account, or the app-wide filters.
    package let onOpenCalendarSettings: (SettingsCategory) -> Void

    @Environment(AppSettings.self) private var settings
    @Environment(CalendarProviderCollection.self) private var googleCalendarStore
    @Environment(MacCalendarStore.self) private var macCalendarStore
    @Environment(CalendarAutoRecordingStore.self) private var calendarAutoRecordingStore

    package var body: some View {
        Section {
            if !settings.enabledCalendarSources.isEmpty, !agenda.events.isEmpty {
                ForEach(agenda.events, id: \.displayID) { event in
                    MenuBarCalendarEventRow(
                        event: event,
                        now: now,
                        canJoinAndRecord: event.conferenceURI != nil && canStartRecording,
                        canJoin: event.conferenceURI != nil,
                        canShowInCalendar: event.url != nil,
                        isAutoRecordingEnabled: calendarAutoRecordingStore.isEnabled(for: event),
                        onJoinAndRecord: { onJoinAndRecordEvent(event) },
                        onJoin: { onJoinEvent(event) },
                        onShowInCalendar: { onShowEventInCalendar(event) },
                        onSetAutoRecording: { calendarAutoRecordingStore.setEnabled($0, for: event) }
                    )
                }
            } else if settings.enabledCalendarSources.isEmpty {
                statusLabel(L10n.calendarNoSourcesEnabledTitle, systemImage: "calendar.badge.exclamationmark")
                calendarSettingsButton(.calendar)
            } else if isLoading {
                statusLabel(L10n.calendarLoading, systemImage: "arrow.triangle.2.circlepath")
            } else if let issueTitle = sourceIssueTitle {
                statusLabel(issueTitle, systemImage: "calendar.badge.exclamationmark")
                calendarSettingsButton(.calendar)
            } else if agenda.hasEventsExcludedByFilter {
                statusLabel(L10n.calendarNoEventsMatchFiltersTitle, systemImage: "line.3.horizontal.decrease.circle")
                calendarSettingsButton(.eventDisplay)
            } else {
                statusLabel(L10n.menuBarNoMoreEventsToday, systemImage: "calendar.badge.checkmark")
            }
        } header: {
            Text(L10n.today)
                .font(.dahliaSectionHeader)
        }
    }

    private func statusLabel(_ title: String, systemImage: String) -> some View {
        Label(title, systemImage: systemImage)
            .disabled(true)
    }

    private func calendarSettingsButton(_ category: SettingsCategory) -> some View {
        Button(L10n.menuBarOpenCalendarSettings, systemImage: "gearshape") { onOpenCalendarSettings(category) }
    }

    private var isLoading: Bool {
        (settings.values.isCalendarSourceEnabled(.google) && googleCalendarStore.state == .loading)
            || (settings.values.isCalendarSourceEnabled(.macOS) && macCalendarStore.state == .loading)
    }

    private var sourceIssueTitle: String? {
        if settings.values.isCalendarSourceEnabled(.google) {
            switch googleCalendarStore.state {
            case .unconfigured:
                return L10n.googleCalendarClientIDMissingTitle
            case .signedOut:
                return L10n.googleCalendarSignInRequiredTitle
            case .needsCalendarSelection:
                return L10n.calendarSelectionRequiredTitle
            case .failed:
                return L10n.googleCalendarLoadFailedTitle
            case .loading, .loaded:
                break
            }
        }

        if settings.values.isCalendarSourceEnabled(.macOS) {
            switch macCalendarStore.state {
            case .notDetermined:
                return L10n.macOSCalendarAccessRequiredTitle
            case .accessDenied:
                return L10n.macOSCalendarAccessDeniedTitle
            case .needsCalendarSelection:
                return L10n.calendarSelectionRequiredTitle
            case .failed:
                return L10n.macOSCalendarLoadFailedTitle
            case .loading, .loaded:
                break
            }
        }

        return nil
    }
}
