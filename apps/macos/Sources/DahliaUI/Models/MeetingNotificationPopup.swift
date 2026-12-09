import DahliaFoundation
import Foundation

package struct MeetingNotificationPopup: Identifiable {
    package enum Action: String, Identifiable {
        case joinAndStartRecording
        case join
        case startRecording
        case close

        package var id: String { rawValue }

        package var title: String {
            switch self {
            case .joinAndStartRecording: L10n.joinAndStartRecording
            case .join: L10n.join
            case .startRecording: L10n.startRecording
            case .close: L10n.close
            }
        }

        package var isPrimary: Bool {
            self == .joinAndStartRecording || self == .startRecording
        }

        package var systemImage: String {
            switch self {
            case .joinAndStartRecording: "video.badge.waveform.fill"
            case .join: "video.fill"
            case .startRecording: "mic.and.signal.meter.fill"
            case .close: "xmark"
            }
        }

        package func perform(
            for meeting: DetectedMeeting,
            onStartRecording: (DetectedMeeting) -> Void,
            onJoinMeeting: (DetectedMeeting) -> Void,
            onJoinAndStartRecording: (DetectedMeeting) -> Void
        ) {
            switch self {
            case .joinAndStartRecording:
                onJoinAndStartRecording(meeting)
            case .join:
                onJoinMeeting(meeting)
            case .startRecording:
                onStartRecording(meeting)
            case .close:
                break
            }
        }
    }

    package let id: String
    package let meeting: DetectedMeeting
    package let title: String
    package let subtitle: String?
    package let body: String
    package let isCalendarNotification: Bool

    package var calendarDescription: String? {
        guard let description = meeting.calendarEvent?.description.nilIfBlank else { return nil }
        let boundedDescription = String(description.prefix(4000))
        let plainText = boundedDescription
            .replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
        return plainText.nilIfBlank
    }

    package var actions: [Action] {
        if meeting.calendarEvent?.conferenceURI != nil {
            [.joinAndStartRecording, .join, .close]
        } else {
            [.startRecording, .close]
        }
    }

    package init(id: String, meeting: DetectedMeeting, title: String, subtitle: String? = nil, body: String, isCalendarNotification: Bool) {
        self.id = id
        self.meeting = meeting
        self.title = title
        self.subtitle = subtitle
        self.body = body
        self.isCalendarNotification = isCalendarNotification
    }
}
