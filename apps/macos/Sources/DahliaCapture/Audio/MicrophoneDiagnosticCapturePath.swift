import DahliaFoundation

package enum MicrophoneDiagnosticCapturePath: String, CaseIterable, Identifiable, Sendable {
    case coreAudioRaw
    case coreAudioEchoCancellation

    package var id: Self { self }
}
