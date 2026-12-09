import SwiftUI

package struct MeetingNotificationFeedbackPresentation: ViewModifier {
    package let feedback: MeetingNotificationFeedback

    package func body(content: Content) -> some View {
        content
            .disabled(feedback.current != nil)
            .accessibilityHidden(feedback.current != nil)
            .dahliaModal {
                if let meeting = feedback.current {
                    MeetingNotificationRecordingFailureView(
                        meeting: meeting,
                        onClose: { feedback.acknowledge(meeting.id) }
                    )
                    .id(meeting.id)
                }
            }
    }

}
