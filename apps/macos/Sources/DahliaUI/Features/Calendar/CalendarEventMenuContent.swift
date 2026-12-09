import DahliaFoundation
import SwiftUI

/// Shared event options for the menu bar and the main window.
package struct CalendarEventMenuContent: View {
    package let event: CalendarEvent
    package let canJoinAndRecord: Bool
    package let canJoin: Bool
    package let canShowInCalendar: Bool
    package let isAutoRecordingEnabled: Bool
    package let onJoinAndRecord: () -> Void
    package let onJoin: () -> Void
    package let onShowInCalendar: () -> Void
    package let onSetAutoRecording: (Bool) -> Void

    package var body: some View {
        if let joinTitle = Self.joinTitle(for: event.conferenceURI) {
            Button(joinTitle, systemImage: "video.fill", action: canJoinAndRecord ? onJoinAndRecord : onJoin)
                .disabled(!canJoin)

            Divider()
        }

        detailLabel(Self.detailTimeText(for: event), systemImage: "clock")

        if let location = event.location {
            detailLabel(location, systemImage: "mappin.and.ellipse")
        }

        ForEach(event.meetingRoomNames, id: \.self) { roomName in
            detailLabel(roomName, systemImage: "door.left.hand.closed")
        }

        Divider()

        if !event.isAllDay {
            Toggle(L10n.calendarAutoRecording, systemImage: "timer", isOn: autoRecordingBinding)

            Divider()
        }

        Button(L10n.calendarOpenInCalendar, systemImage: "calendar", action: onShowInCalendar)
            .disabled(!canShowInCalendar)
    }

    package static func joinTitle(for conferenceURI: URL?) -> String? {
        guard let conferenceURI else { return nil }
        guard let service = MeetingLinkService(conferenceURL: conferenceURI) else { return L10n.join }
        return L10n.joinMeetingService(service.displayName)
    }

    private func detailLabel(_ text: String, systemImage: String) -> some View {
        Label(text, systemImage: systemImage)
            .disabled(true)
    }

    private var autoRecordingBinding: Binding<Bool> {
        Binding(
            get: { isAutoRecordingEnabled },
            set: { isEnabled in onSetAutoRecording(isEnabled) }
        )
    }

    package static func detailTimeText(for event: CalendarEvent) -> String {
        guard !event.isAllDay else { return L10n.calendarAllDay }
        let isSameDay = Calendar.autoupdatingCurrent.isDate(event.startDate, inSameDayAs: event.endDate)
        return (event.startDate ..< event.endDate).formatted(date: isSameDay ? .omitted : .abbreviated, time: .shortened)
    }

    package init(
        event: CalendarEvent,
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
