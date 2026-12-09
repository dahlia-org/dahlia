import Foundation

package enum RecordingAudioSource: String, Codable, Sendable {
    case microphone
    case system

    package var audioSource: String {
        switch self {
        case .microphone: "mic"
        case .system: "system"
        }
    }

    package init?(audioSource: String?) {
        switch audioSource {
        case "mic":
            self = .microphone
        case "system":
            self = .system
        default:
            return nil
        }
    }

    package var fileName: String { "\(rawValue).caf" }
}
