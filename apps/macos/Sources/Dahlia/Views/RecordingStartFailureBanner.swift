import SwiftUI

/// Start failures belong to the attempted action, even when no Meeting survives rollback.
struct RecordingStartFailureBanner: View {
    @ObservedObject var viewModel: CaptionViewModel

    var body: some View {
        if let message = viewModel.recordingStartFailure {
            DetailErrorBanner(message: message, tint: .red, onDismiss: viewModel.dismissRecordingStartFailure)
                .textSelection(.enabled)
                .background(Color(nsColor: .windowBackgroundColor))
        }
    }
}
