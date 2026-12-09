import Foundation

/// ミーティングの状態。
package enum MeetingStatus: String, Codable, Sendable {
    case transcriptNotFound = "TRANSCRIPT_NOT_FOUND"
    case processingTranscript = "PROCESSING_TRANSCRIPT"
    case ready = "READY"

    package static func normalized(rawValue: String) -> Self? {
        switch rawValue.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() {
        case "TRANSCRIPT_NOT_FOUND":
            .transcriptNotFound
        case "PROCESSING_TRANSCRIPT":
            .processingTranscript
        case "READY", "RECORDING":
            .ready
        default:
            nil
        }
    }
}
