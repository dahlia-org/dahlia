import Foundation

/// Startup failed after the durable reset boundary; retry must keep that session rather than reset it again.
package struct ChatFreshSessionCommittedError: LocalizedError {
    package let underlyingError: any Error

    package var errorDescription: String? { underlyingError.localizedDescription }

    package init(underlyingError: any Error) {
        self.underlyingError = underlyingError
    }
}
