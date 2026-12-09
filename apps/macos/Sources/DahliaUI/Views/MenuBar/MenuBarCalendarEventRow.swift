import DahliaFoundation
import SwiftUI

package struct MenuBarCalendarEventRow: View {
    package let event: CalendarEvent
    package let now: Date
    package let canJoinAndRecord: Bool
    package let canJoin: Bool
    package let canShowInCalendar: Bool
    package let isAutoRecordingEnabled: Bool
    package let onJoinAndRecord: () -> Void
    package let onJoin: () -> Void
    package let onShowInCalendar: () -> Void
    package let onSetAutoRecording: (Bool) -> Void

    package var body: some View {
        Group {
            if canJoin {
                Menu(content: menuContent, label: menuLabel, primaryAction: canJoinAndRecord ? onJoinAndRecord : onJoin)
            } else {
                Menu(content: menuContent, label: menuLabel)
            }
        }
        .accessibilityLabel(accessibilityLabel)
    }

    private func menuContent() -> some View {
        CalendarEventMenuContent(
            event: event,
            canJoinAndRecord: canJoinAndRecord,
            canJoin: canJoin,
            canShowInCalendar: canShowInCalendar,
            isAutoRecordingEnabled: isAutoRecordingEnabled,
            onJoinAndRecord: onJoinAndRecord,
            onJoin: onJoin,
            onShowInCalendar: onShowInCalendar,
            onSetAutoRecording: onSetAutoRecording
        )
    }

    private func menuLabel() -> some View {
        Label {
            HStack {
                Text(CalendarEventTitle.attributed(menuTitle, for: event))

                if isAutoRecordingEnabled {
                    Image(systemName: "timer")
                        .accessibilityHidden(true)
                }
            }
        } icon: {
            MenuBarCalendarParticipationIndicator(isAttending: event.isAttending)
        }
    }

    private var isOngoing: Bool {
        !event.isAllDay && event.startDate <= now && event.endDate > now
    }

    private var menuTitle: String {
        let progress = isOngoing ? " · \(L10n.menuBarInProgress)" : ""
        return "\(timeText)  \(event.resolvedMeetingTitle)\(progress)"
    }

    private var accessibilityLabel: String {
        let participation = event.isAttending ? ", \(L10n.calendarAttending)" : ""
        let autoRecording = isAutoRecordingEnabled ? ", \(L10n.calendarAutoRecordingScheduled)" : ""
        return "\(event.resolvedMeetingTitle), \(timeText), \(event.calendarName)\(participation)\(autoRecording)"
    }

    private var timeText: String {
        if event.isAllDay {
            L10n.calendarAllDay
        } else {
            event.startDate.formatted(date: .omitted, time: .shortened)
        }
    }

    package init(
        event: CalendarEvent,
        now: Date,
        canJoinAndRecord: Bool,
        canJoin: Bool,
        canShowInCalendar: Bool,
        isAutoRecordingEnabled: Bool,
        onJoinAndRecord: @escaping () -> Void,
        onJoin: @escaping () -> Void,
        onShowInCalendar: @escaping () -> Void,
        onSetAutoRecording: @escaping (Bool) -> Void
    ) {
        self.event = event
        self.now = now
        self.canJoinAndRecord = canJoinAndRecord
        self.canJoin = canJoin
        self.canShowInCalendar = canShowInCalendar
        self.isAutoRecordingEnabled = isAutoRecordingEnabled
        self.onJoinAndRecord = onJoinAndRecord
        self.onJoin = onJoin
        self.onShowInCalendar = onShowInCalendar
        self.onSetAutoRecording = onSetAutoRecording
    }
}
