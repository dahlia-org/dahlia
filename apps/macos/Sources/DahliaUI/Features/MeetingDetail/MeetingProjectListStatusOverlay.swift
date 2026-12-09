import DahliaFoundation
import SwiftUI

package struct MeetingProjectListStatusOverlay: View {
    package let isLoaded: Bool
    package let error: String?
    package let isEmpty: Bool
    package let onRetry: () -> Void

    package var body: some View {
        if !isLoaded {
            ProgressView()
        } else if let error {
            ContentUnavailableView {
                Label(L10n.meetingListLoadFailed, systemImage: "exclamationmark.triangle")
            } description: {
                Text(error)
            } actions: {
                Button(L10n.retry, action: onRetry)
            }
        } else if isEmpty {
            ContentUnavailableView(L10n.noMeetingsYet, systemImage: "waveform")
        }
    }

}
