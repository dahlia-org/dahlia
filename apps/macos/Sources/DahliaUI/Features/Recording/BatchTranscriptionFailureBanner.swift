import DahliaFoundation
import SwiftUI

package struct BatchTranscriptionFailureBanner: View {
    package let message: String
    package let canRetry: Bool
    package let isRetranscription: Bool
    package let onRetry: () -> Void
    package let onDiscard: () -> Void
    package let onKeepCurrentTranscript: () -> Void
    @State private var isConfirmingDiscard = false

    package var body: some View {
        VStack(alignment: .leading) {
            Label(L10n.batchTranscriptionFailed(message), systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)

            HStack {
                if canRetry {
                    Button(L10n.retryBatchTranscription, systemImage: "arrow.clockwise", action: onRetry)
                        .buttonStyle(.dahlia(.primary))
                }

                Spacer()

                if isRetranscription {
                    Button(L10n.keepCurrentTranscript, action: onKeepCurrentTranscript)
                } else {
                    Button(L10n.discardFailedBatchRecording, role: .destructive) {
                        isConfirmingDiscard = true
                    }
                }
            }
        }
        .padding()
        .background(
            .orange.opacity(0.08),
            in: RoundedRectangle(cornerRadius: DahliaDesign.Feedback.cornerRadius)
        )
        .padding(.horizontal, DahliaDesign.detailHorizontalPadding)
        .padding(.vertical, 4)
        .confirmationDialog(
            L10n.discardFailedBatchRecordingConfirmation,
            isPresented: $isConfirmingDiscard,
            titleVisibility: .visible
        ) {
            Button(L10n.discardFailedBatchRecording, role: .destructive, action: onDiscard)
            Button(L10n.cancel, role: .cancel) {}
        } message: {
            Text(L10n.discardFailedBatchRecordingDescription)
        }
    }

    package init(
        message: String,
        canRetry: Bool,
        isRetranscription: Bool,
        onRetry: @escaping () -> Void,
        onDiscard: @escaping () -> Void,
        onKeepCurrentTranscript: @escaping () -> Void
    ) {
        self.message = message
        self.canRetry = canRetry
        self.isRetranscription = isRetranscription
        self.onRetry = onRetry
        self.onDiscard = onDiscard
        self.onKeepCurrentTranscript = onKeepCurrentTranscript
    }
}
