package enum LiveSubtitleSourceMode: String, Sendable {
    case systemAudioOnly
    case includeMicrophone

    package static let defaultMode: Self = .systemAudioOnly

    package init(storedRawValue: String) {
        self = Self(rawValue: storedRawValue) ?? .defaultMode
    }

    package init(includesMicrophone: Bool) {
        self = includesMicrophone ? .includeMicrophone : .systemAudioOnly
    }

    package var includesMicrophone: Bool {
        self == .includeMicrophone
    }

    package func includesAudioSource(_ audioSource: String?) -> Bool {
        switch self {
        case .systemAudioOnly:
            audioSource == "system"
        case .includeMicrophone:
            audioSource == nil || audioSource == "system" || audioSource == "mic"
        }
    }
}
