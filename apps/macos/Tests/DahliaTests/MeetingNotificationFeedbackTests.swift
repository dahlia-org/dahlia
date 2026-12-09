@testable import DahliaUI
#if canImport(Testing)
    import Testing
    @testable import Dahlia

    @MainActor
    struct MeetingNotificationFeedbackTests {
        @Test
        func acknowledgementsPreserveEveryRejectedMeetingIncludingNewArrivals() {
            let feedback = MeetingNotificationFeedback()
            let meetings = ["B", "C", "D", "E"].map {
                DetectedMeeting(title: $0, appName: "Example", bundleIdentifier: "example", calendarEvent: nil)
            }
            #expect(feedback.current == nil)
            feedback.enqueue(meetings[0])
            feedback.enqueue(meetings[1])
            #expect(feedback.current?.id == meetings[0].id)
            // D arrives while B is displayed; acknowledging B must retain both C and D.
            feedback.enqueue(meetings[2])
            feedback.acknowledge(meetings[0].id)
            #expect(feedback.current?.id == meetings[1].id)
            feedback.acknowledge(meetings[0].id)
            #expect(feedback.current?.id == meetings[1].id)
            feedback.acknowledge(meetings[1].id)
            #expect(feedback.current?.id == meetings[2].id)
            feedback.acknowledge(meetings[2].id)
            #expect(feedback.current == nil)
            // A rejection after the previous dismissal starts a fresh presentation.
            feedback.enqueue(meetings[3])
            #expect(feedback.current?.id == meetings[3].id)
            feedback.acknowledge(meetings[3].id)
            feedback.acknowledge(meetings[3].id)
            #expect(feedback.current == nil)
        }
    }
#endif
