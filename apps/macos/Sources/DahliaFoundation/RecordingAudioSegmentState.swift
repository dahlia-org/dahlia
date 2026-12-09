package enum RecordingAudioSegmentState: String, Codable, CaseIterable, Sendable {
    case recording
    case finalizing
    case ready
    case purgePending
    case purged
    case failed
}
