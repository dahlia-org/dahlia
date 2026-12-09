import DahliaCalendar
import DahliaDomain
import DahliaFoundation
import SwiftUI

/// Today's next few calendar events for a sidebar `List`, with a row that opens the full schedule.
package struct MainSidebarUpcomingEventsSection: View {
    package static let maximumVisibleEvents = 5
    private static let refreshInterval: TimeInterval = 300

    @Environment(AppSettings.self) private var settings
    @Environment(CalendarSourceCoordinator.self) private var calendarSourceCoordinator
    package let isShowingSchedule: Bool
    package let canChangeDisplayedMeeting: Bool
    /// The event whose unsaved draft meeting is open in the main area.
    package let openDraftEventID: String?
    package let onSelectEvent: (CalendarEvent) -> Void
    package let onShowSchedule: () -> Void
    package let canStartRecording: Bool
    package let onJoinEvent: (CalendarEvent) -> Void
    package let onOpenMeetingLink: (CalendarEvent) -> Void

    @Environment(CalendarAutoRecordingStore.self) private var calendarAutoRecordingStore

    @State private var isExpanded = true
    /// Ticks on each minute so ended events leave the list and the day boundary stays current while the sidebar stays open.
    @State private var now = Date.now

    package var body: some View {
        MeetingSidebarListGroupLabel(
            title: L10n.upcomingEvents,
            isExpanded: isExpanded,
            onToggleExpansion: { isExpanded.toggle() }
        )
        .task(id: settings.enabledCalendarSources) {
            var nextRefresh = Date.distantPast
            while !Task.isCancelled {
                now = .now
                if now >= nextRefresh {
                    // Each refresh also rewrites the cached events, so ask no more often than the stores fetch.
                    nextRefresh = now.addingTimeInterval(Self.refreshInterval)
                    await calendarSourceCoordinator.refreshEnabledSources(settings.enabledCalendarSources)
                }
                let nextMinute = Calendar.autoupdatingCurrent.nextDate(
                    after: .now,
                    matching: DateComponents(second: 0),
                    matchingPolicy: .nextTime
                ) ?? .now.addingTimeInterval(60)
                do {
                    try await Task.sleep(for: .seconds(max(1, nextMinute.timeIntervalSinceNow)))
                } catch {
                    return
                }
            }
        }

        if isExpanded {
            ForEach(visibleEvents, id: \.displayID) { event in
                MainSidebarUpcomingEventRow(
                    event: event,
                    now: now,
                    isSelected: event.displayID == openDraftEventID,
                    canSelectEvent: canChangeDisplayedMeeting,
                    canStartRecording: canStartRecording,
                    isAutoRecordingEnabled: calendarAutoRecordingStore.isEnabled(for: event),
                    onSelect: { onSelectEvent(event) },
                    onJoin: { onJoinEvent(event) },
                    onOpenMeetingLink: { onOpenMeetingLink(event) },
                    onSetAutoRecording: { calendarAutoRecordingStore.setEnabled($0, for: event) }
                )
                .listRowInsets(.vertical, 1.5)
                .listRowSeparator(.hidden)
            }

            Button(action: onShowSchedule) {
                MainSidebarNavigationLabel(
                    title: L10n.showAll,
                    systemImage: "ellipsis",
                    isSelected: isShowingSchedule
                )
                .font(.dahliaBody)
            }
            .buttonStyle(.plain)
            .disabled(!canChangeDisplayedMeeting)
            .listRowInsets(.vertical, 1.5)
            .listRowSeparator(.hidden)
            .help(L10n.calendarScheduleTitle)
            .accessibilityAddTraits(isShowingSchedule ? .isSelected : [])
        }
    }

    package static func visibleEvents(
        from upcomingEvents: [CalendarEvent],
        now: Date,
        calendar: Calendar = .autoupdatingCurrent
    ) -> [CalendarEvent] {
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now
        return Array(upcomingEvents.filter { $0.startDate < tomorrow }.prefix(maximumVisibleEvents))
    }

}

private extension MainSidebarUpcomingEventsSection {
    var visibleEvents: [CalendarEvent] {
        Self.visibleEvents(from: calendarSourceCoordinator.visibleUpcomingEvents(
            for: settings.enabledCalendarSources,
            filter: settings.calendarEventFilter,
            now: now
        ), now: now)
    }
}
