import Foundation

package enum RecordingProcessingMethod: String, Codable, CaseIterable, Identifiable {
    case transcript, cloudTranscription, audio
    package var id: String { rawValue }
    package var displayName: String {
        switch self {
        case .transcript: L10n.processingLocalTranscription
        case .cloudTranscription: L10n.processingCloudTranscription
        case .audio: L10n.processingDirectAudio
        }
    }
}
