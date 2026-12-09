import SwiftUI

/// Start failures belong to the attempted action, even when no Meeting survives rollback.
package struct RecordingStartFailureBanner: View {
    package let message: String?
    package let onDismiss: () -> Void

    package var body: some View {
        if let message {
            DetailErrorBanner(message: message, tint: .red, onDismiss: onDismiss)
                .textSelection(.enabled)
                .background(Color(nsColor: .windowBackgroundColor))
        }
    }

}
