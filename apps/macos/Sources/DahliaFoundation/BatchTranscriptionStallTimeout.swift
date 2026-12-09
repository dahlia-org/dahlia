import Foundation

package enum BatchTranscriptionStallTimeout: Int, CaseIterable, Identifiable, Sendable {
    case oneMinute = 1
    case twoMinutes = 2
    case threeMinutes = 3

    package static let defaultValue: Self = .oneMinute

    package var id: Int { rawValue }

    package var duration: Duration {
        .seconds(rawValue * 60)
    }

    package var displayName: String {
        L10n.batchTranscriptionStallTimeoutMinutes(rawValue)
    }

    package static func resolved(rawValue: Int) -> Self {
        Self(rawValue: rawValue) ?? defaultValue
    }
}
