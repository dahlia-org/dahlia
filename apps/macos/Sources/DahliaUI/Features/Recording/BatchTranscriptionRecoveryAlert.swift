import Foundation

package struct BatchTranscriptionRecoveryAlert: Identifiable {
    package let id = UUID()
    package let message: String

    package init(message: String) {
        self.message = message
    }
}
