import Foundation
import Observation

@MainActor
@Observable
final class MeetingNotificationFeedback {
    private var meetings: [DetectedMeeting] = []

    var current: DetectedMeeting? { meetings.first }

    func enqueue(_ meeting: DetectedMeeting) {
        meetings.append(meeting)
    }

    func acknowledge(_ meetingID: UUID) {
        guard current?.id == meetingID else { return }
        meetings.removeFirst()
    }
}
