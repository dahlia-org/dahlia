import DahliaFoundation

package enum MicrophoneDiagnosticCapturePath: String, CaseIterable, Identifiable, Sendable {
    case screenCaptureRaw
    case screenCaptureEchoCancellation

    package var id: Self { self }
}
