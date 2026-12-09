package enum BatchFailureKind: String, Codable, Sendable {
    case recordingStorage
    case recordingRecovery
    case recordingAudioPermanent
    case transcription
    case transcriptionStalled
    case transcriptionInterrupted
}
