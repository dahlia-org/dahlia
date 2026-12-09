import DahliaFoundation
import SwiftUI

package struct RecordingActivityIcon: View {
    package let mode: TranscriptionMode

    package var body: some View {
        Image(systemName: systemImage)
            .font(.dahliaBody)
            .symbolRenderingMode(.hierarchical)
            .foregroundStyle(.red)
            .frame(width: 18)
            .accessibilityHidden(true)
    }

    private var systemImage: String {
        mode == .realtime ? "waveform.badge.microphone" : "record.circle.fill"
    }

}
