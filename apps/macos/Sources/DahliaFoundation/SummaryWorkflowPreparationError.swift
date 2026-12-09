import Foundation

package enum SummaryWorkflowPreparationError: LocalizedError {
    case meetingUnavailable
    case emptyTranscript

    package var errorDescription: String? {
        switch self {
        case .meetingUnavailable: L10n.meetingUnavailable
        case .emptyTranscript: L10n.transcriptEmpty
        }
    }
}
