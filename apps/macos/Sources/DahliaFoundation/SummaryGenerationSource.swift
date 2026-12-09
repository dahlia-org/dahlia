package enum SummaryGenerationSource: String, Codable, CaseIterable, Identifiable, Sendable {
    case transcript
    case audio

    package var id: Self { self }

    package var processingMethod: RecordingProcessingMethod {
        switch self {
        case .transcript: .transcript
        case .audio: .audio
        }
    }
}
