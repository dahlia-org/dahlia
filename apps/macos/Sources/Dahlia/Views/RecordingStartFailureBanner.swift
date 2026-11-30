import SwiftUI

/// Start failures belong to the attempted action, even when no Meeting survives rollback.
struct RecordingStartFailureBanner: View {
    let message: String?
    let onDismiss: () -> Void

    var body: some View {
        if let message {
            DetailErrorBanner(message: message, tint: .red, onDismiss: onDismiss)
                .textSelection(.enabled)
                .background(Color(nsColor: .windowBackgroundColor))
        }
    }
}
