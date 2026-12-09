import DahliaFoundation
import SwiftUI

package struct MeetingNotificationRecordingFailureView: View {
    package let meeting: DetectedMeeting
    package let onClose: () -> Void

    package var body: some View {
        ZStack {
            DahliaModalBackdrop(action: onClose)

            VStack(alignment: .leading, spacing: 20) {
                Text(L10n.startRecording)
                    .font(.dahliaTitle3)
                Text(L10n.notificationRecordingUnavailable(meeting.title))
                    .fixedSize(horizontal: false, vertical: true)

                HStack {
                    Spacer()
                    Button(L10n.close, action: onClose)
                        .buttonStyle(.dahlia(.primary))
                        .keyboardShortcut(.cancelAction)
                }
            }
            .padding(24)
            .frame(width: 420)
            .dahliaModalSurface()
        }
    }

}
