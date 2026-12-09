import Foundation
import Observation

@MainActor
@Observable
package final class MeetingNotificationFeedback {
    private var meetings: [DetectedMeeting] = []

    package var current: DetectedMeeting? { meetings.first }

    package func enqueue(_ meeting: DetectedMeeting) {
        meetings.append(meeting)
    }

    package func acknowledge(_ meetingID: UUID) {
        guard current?.id == meetingID else { return }
        meetings.removeFirst()
    }

    package init() {}
}
