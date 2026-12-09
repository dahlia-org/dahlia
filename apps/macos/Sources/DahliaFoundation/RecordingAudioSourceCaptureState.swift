package enum RecordingAudioSourceCaptureState: String, Codable, CaseIterable, Sendable {
    case planned
    case active
    case ended
    case failed
}
